import { defineConfig, type Plugin } from "vite";
import react from "@vitejs/plugin-react";

// Browser-only development proxy for the on-device engine (net.js `devBase` path). The Tauri app never uses it:
// there, requests go through the Rust `http_request` command.
const MOBILE_UA =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";

function devFetchProxy(): Plugin {
  const skip = new Set(["content-encoding", "content-length", "transfer-encoding", "connection", "set-cookie"]);
  return {
    name: "pulse-dev-fetch",
    apply: "serve",
    configureServer(server) {
      server.middlewares.use("/dev/stream", async (req, res) => {
        try {
          const target = new URL(req.url ?? "", "http://localhost").searchParams.get("url") ?? "";
          if (!/^https:\/\/[^/]+\.googlevideo\.com\//.test(target)) {
            res.statusCode = 403;
            res.end("host not allowed");
            return;
          }
          const m = /bytes=(\d+)-(\d*)/.exec(String(req.headers.range ?? ""));
          const start = m ? Number(m[1]) : 0;
          const end = Math.min(m?.[2] ? Number(m[2]) : Infinity, start + 2 * 1024 * 1024 - 1);
          const upstream = await fetch(target, { headers: { "user-agent": MOBILE_UA, range: `bytes=${start}-${end}` } });
          res.statusCode = upstream.status;
          for (const k of ["content-type", "content-range"]) {
            const v = upstream.headers.get(k);
            if (v) res.setHeader(k, v);
          }
          const body = Buffer.from(await upstream.arrayBuffer());
          res.setHeader("accept-ranges", "bytes");
          res.setHeader("content-length", body.length);
          res.end(body);
        } catch (e) {
          res.statusCode = 502;
          res.end(String(e));
        }
      });
      server.middlewares.use("/dev/fetch", async (req, res) => {
        try {
          const u = new URL(req.url ?? "", "http://localhost");
          const target = u.searchParams.get("url");
          if (!target || !/^https:\/\//.test(target)) {
            res.statusCode = 400;
            res.end("bad url");
            return;
          }
          const fwd = JSON.parse(String(req.headers["x-fwd"] ?? "{}")) as { method?: string; headers?: Record<string, string> };
          const chunks: Buffer[] = [];
          for await (const c of req) chunks.push(c as Buffer);
          const method = fwd.method ?? req.method ?? "GET";
          const upstream = await fetch(target, {
            method,
            headers: fwd.headers,
            body: method === "GET" || method === "HEAD" ? undefined : Buffer.concat(chunks),
          });
          res.statusCode = upstream.status;
          upstream.headers.forEach((v, k) => {
            if (!skip.has(k.toLowerCase())) res.setHeader(k, v);
          });
          res.setHeader("access-control-allow-origin", "*");
          res.end(Buffer.from(await upstream.arrayBuffer()));
        } catch (e) {
          res.statusCode = 502;
          res.end(String(e));
        }
      });
    },
  };
}

export default defineConfig({
  plugins: [react(), devFetchProxy()],
  clearScreen: false,
  server: {
    port: 1420,
    strictPort: true,
    watch: {
      ignored: ["**/src-tauri/**"],
    },
  },
});
