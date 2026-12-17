use base64::Engine as _;
use directories::ProjectDirs;
use reqwest::header::{HeaderMap, HeaderName, HeaderValue};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::net::IpAddr;
use std::path::PathBuf;
use std::str::FromStr;
use std::time::Duration;
use tauri::{
    menu::{Menu, MenuItem},
    tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent},
    Manager, State,
};

const MOBILE_UA: &str = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";
const STREAM_CHUNK: u64 = 2 * 1024 * 1024;

struct AppState {
    http: reqwest::Client,
    data_dir: PathBuf,
    downloads_dir: PathBuf,
}

#[derive(Deserialize)]
struct HttpRequestArgs {
    url: String,
    method: Option<String>,
    headers: Option<HashMap<String, String>>,
    body: Option<String>,
    binary: Option<bool>,
}

#[derive(Serialize)]
struct HttpResponsePayload {
    status: u16,
    headers: HashMap<String, String>,
    data: String,
}

#[derive(Serialize)]
struct DownloadEntry {
    id: String,
    path: String,
    bytes: u64,
}

#[tauri::command]
async fn http_request(
    state: State<'_, AppState>,
    args: HttpRequestArgs,
) -> Result<HttpResponsePayload, String> {
    let method = reqwest::Method::from_bytes(
        args.method
            .unwrap_or_else(|| "GET".to_string())
            .to_uppercase()
            .as_bytes(),
    )
    .map_err(|e| e.to_string())?;

    let mut header_map = HeaderMap::new();
    if let Some(hdrs) = args.headers {
        for (k, v) in hdrs {
            if let (Ok(name), Ok(val)) = (HeaderName::from_str(&k), HeaderValue::from_str(&v)) {
                header_map.insert(name, val);
            }
        }
    }

    let mut req = state.http.request(method, &args.url).headers(header_map);
    if let Some(body) = args.body {
        req = req.body(body);
    }

    let resp = req.send().await.map_err(|e| e.to_string())?;
    let status = resp.status().as_u16();
    let mut out_headers = HashMap::new();
    for (k, v) in resp.headers() {
        if let Ok(s) = v.to_str() {
            out_headers.insert(k.as_str().to_string(), s.to_string());
        }
    }

    let bytes = resp.bytes().await.map_err(|e| e.to_string())?;
    let data = if args.binary.unwrap_or(false) {
        base64::engine::general_purpose::STANDARD.encode(&bytes)
    } else {
        String::from_utf8_lossy(&bytes).into_owned()
    };

    Ok(HttpResponsePayload {
        status,
        headers: out_headers,
        data,
    })
}

#[tauri::command]
async fn read_data_file(state: State<'_, AppState>, name: String) -> Result<Option<String>, String> {
    if name.contains("..") || name.contains('/') || name.contains('\\') {
        return Err("Invalid filename".into());
    }
    let path = state.data_dir.join(name);
    match tokio::fs::read_to_string(&path).await {
        Ok(s) => Ok(Some(s)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(e.to_string()),
    }
}

#[tauri::command]
async fn write_data_file(
    state: State<'_, AppState>,
    name: String,
    contents: String,
) -> Result<(), String> {
    if name.contains("..") || name.contains('/') || name.contains('\\') {
        return Err("Invalid filename".into());
    }
    tokio::fs::create_dir_all(&state.data_dir)
        .await
        .map_err(|e| e.to_string())?;
    let path = state.data_dir.join(name);
    let tmp = path.with_extension("tmp");
    tokio::fs::write(&tmp, contents)
        .await
        .map_err(|e| e.to_string())?;
    tokio::fs::rename(&tmp, &path)
        .await
        .map_err(|e| e.to_string())?;
    Ok(())
}

#[tauri::command]
async fn download_track(
    state: State<'_, AppState>,
    id: String,
    url: String,
) -> Result<DownloadEntry, String> {
    let safe_id: String = id
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-')
        .collect();
    if safe_id.is_empty() {
        return Err("Invalid track ID".into());
    }
    tokio::fs::create_dir_all(&state.downloads_dir)
        .await
        .map_err(|e| e.to_string())?;
    let dest = state.downloads_dir.join(format!("{safe_id}.m4a"));
    let resp = state
        .http
        .get(&url)
        .header("User-Agent", MOBILE_UA)
        .send()
        .await
        .map_err(|e| e.to_string())?;
    if !resp.status().is_success() {
        return Err(format!("Download failed: HTTP {}", resp.status()));
    }
    let bytes = resp.bytes().await.map_err(|e| e.to_string())?;
    tokio::fs::write(&dest, &bytes)
        .await
        .map_err(|e| e.to_string())?;
    Ok(DownloadEntry {
        id: safe_id,
        path: dest.to_string_lossy().into_owned(),
        bytes: bytes.len() as u64,
    })
}

#[tauri::command]
async fn list_downloads(state: State<'_, AppState>) -> Result<Vec<DownloadEntry>, String> {
    let mut entries = Vec::new();
    let mut dir = match tokio::fs::read_dir(&state.downloads_dir).await {
        Ok(d) => d,
        Err(_) => return Ok(entries),
    };
    while let Ok(Some(entry)) = dir.next_entry().await {
        let path = entry.path();
        if path.extension().and_then(|s| s.to_str()) == Some("m4a") {
            if let (Some(stem), Ok(meta)) = (path.file_stem().and_then(|s| s.to_str()), entry.metadata().await) {
                entries.push(DownloadEntry {
                    id: stem.to_string(),
                    path: path.to_string_lossy().into_owned(),
                    bytes: meta.len(),
                });
            }
        }
    }
    Ok(entries)
}

#[tauri::command]
async fn delete_download(state: State<'_, AppState>, id: String) -> Result<(), String> {
    let safe_id: String = id
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-')
        .collect();
    let path = state.downloads_dir.join(format!("{safe_id}.m4a"));
    let _ = tokio::fs::remove_file(path).await;
    Ok(())
}

/// Byte range to request upstream: open-ended ranges are capped so playback starts fast and googlevideo doesn't throttle.
fn upstream_range(range: Option<&str>) -> String {
    let parsed = range
        .and_then(|r| r.strip_prefix("bytes="))
        .and_then(|r| r.split(',').next())
        .and_then(|r| r.split_once('-'))
        .and_then(|(a, b)| {
            let start: u64 = a.trim().parse().ok()?;
            let end = b.trim().parse::<u64>().ok();
            Some((start, end))
        });
    let (start, end) = parsed.unwrap_or((0, None));
    let end = end
        .unwrap_or(start + STREAM_CHUNK - 1)
        .min(start + STREAM_CHUNK - 1);
    format!("bytes={start}-{end}")
}

fn stream_error(status: u16, msg: &str) -> tauri::http::Response<Vec<u8>> {
    tauri::http::Response::builder()
        .status(status)
        .header("Access-Control-Allow-Origin", "*")
        .body(msg.as_bytes().to_vec())
        .unwrap()
}

/// Proxies YouTube audio for the <audio> element through the IPv4 client with the iOS user agent the stream URL was issued for.
async fn proxy_stream(
    http: reqwest::Client,
    request: tauri::http::Request<Vec<u8>>,
) -> tauri::http::Response<Vec<u8>> {
    let raw = request.uri().path().trim_start_matches('/');
    let target = match percent_encoding::percent_decode_str(raw).decode_utf8() {
        Ok(t) => t.into_owned(),
        Err(_) => return stream_error(400, "bad url"),
    };
    let host_ok = reqwest::Url::parse(&target)
        .ok()
        .filter(|u| u.scheme() == "https")
        .and_then(|u| u.host_str().map(|h| h.ends_with(".googlevideo.com")))
        .unwrap_or(false);
    if !host_ok {
        return stream_error(403, "host not allowed");
    }
    let range = upstream_range(
        request
            .headers()
            .get("range")
            .and_then(|v| v.to_str().ok()),
    );
    let resp = match http
        .get(&target)
        .header("User-Agent", MOBILE_UA)
        .header("Range", range)
        .timeout(Duration::from_secs(40))
        .send()
        .await
    {
        Ok(r) => r,
        Err(e) => return stream_error(502, &e.to_string()),
    };
    let status = resp.status().as_u16();
    let mut builder = tauri::http::Response::builder()
        .status(status)
        .header("Access-Control-Allow-Origin", "*")
        .header("Accept-Ranges", "bytes");
    for name in ["content-type", "content-range"] {
        if let Some(v) = resp.headers().get(name) {
            builder = builder.header(name, v.as_bytes());
        }
    }
    match resp.bytes().await {
        Ok(body) => builder
            .header("Content-Length", body.len().to_string())
            .body(body.to_vec())
            .unwrap_or_else(|_| stream_error(500, "response build failed")),
        Err(e) => stream_error(502, &e.to_string()),
    }
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let dirs = ProjectDirs::from("com", "youssef", "Pulse")
        .expect("Failed to resolve OS application directories");
    let data_dir = dirs.data_dir().to_path_buf();
    let downloads_dir = dirs.data_local_dir().join("downloads");

    // IPv4-first HTTP client (matches iOS V4Client behavior for YouTube Music streams)
    let http = reqwest::Client::builder()
        .local_address(IpAddr::V4(std::net::Ipv4Addr::UNSPECIFIED))
        .timeout(Duration::from_secs(25))
        .user_agent("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36")
        .build()
        .unwrap_or_else(|_| reqwest::Client::new());

    let app_state = AppState {
        http,
        data_dir,
        downloads_dir,
    };

    tauri::Builder::default()
        .plugin(tauri_plugin_shell::init())
        .manage(app_state)
        .register_asynchronous_uri_scheme_protocol("pulsestream", |ctx, request, responder| {
            let http = ctx.app_handle().state::<AppState>().http.clone();
            tauri::async_runtime::spawn(async move {
                responder.respond(proxy_stream(http, request).await);
            });
        })
        .invoke_handler(tauri::generate_handler![
            http_request,
            read_data_file,
            write_data_file,
            download_track,
            list_downloads,
            delete_download
        ])
        .on_window_event(|window, event| {
            if let tauri::WindowEvent::CloseRequested { api, .. } = event {
                if window.label() == "main" {
                    api.prevent_close();
                    let _ = window.hide();
                }
            }
        })
        .setup(|app| {
            let show = MenuItem::with_id(app, "show", "Show Pulse", true, None::<&str>)?;
            let quit = MenuItem::with_id(app, "quit", "Quit Pulse", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&show, &quit])?;

            let _tray = TrayIconBuilder::new()
                .icon(app.default_window_icon().cloned().unwrap())
                .menu(&menu)
                .tooltip("Pulse")
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "show" => {
                        if let Some(w) = app.get_webview_window("main") {
                            let _ = w.show();
                            let _ = w.set_focus();
                        }
                    }
                    "quit" => {
                        app.exit(0);
                    }
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    } = event
                    {
                        if let Some(w) = tray.app_handle().get_webview_window("main") {
                            let _ = w.show();
                            let _ = w.set_focus();
                        }
                    }
                })
                .build(app)?;

            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("error while running Pulse desktop");
}
