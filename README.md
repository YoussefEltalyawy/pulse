# Pulse

Pulse is a personal, native SwiftUI YouTube Music client for iPhone. It uses the supplied cyan waveform icon and defaults to a bright teal accent (`#00c7d9`, a brighter version of `#008994`).

## Features

- YouTube Music search, albums, artists, playlists, charts, recommendations, radio, and lyrics
- Background audio, lock-screen controls, AirPlay, shuffle, repeat, queue editing, autoplay, and **Play next**
- Custom playlists, liked songs, listening history, saved albums/artists, backup and restore
- Public Spotify playlist import with YouTube Music matching and review before saving
- Offline downloads with high/data-saver quality choices, smart downloads, and export to Files as tagged `.m4a`
- Dark, light, or automatic appearance with custom accent colors
- Optional Google sign-in for your YouTube Music home and likes
- Optional Last.fm discovery source

## Important note

Pulse is for personal and educational use only. It relies on undocumented YouTube Music/InnerTube interfaces, which may break or be restricted at any time and may violate YouTube's terms. Do not use this project for commercial distribution.

## Build a free unsigned IPA with Codemagic

No Mac, paid Apple Developer account, certificates, or CI secrets are required for the normal personal-build path.

1. Push this repository to your GitHub account. A private repository is fine.
2. In Codemagic, connect GitHub and choose this repository.
3. Codemagic should detect `codemagic.yaml`. Start the **Pulse iOS unsigned IPA** workflow.
4. When the build finishes, download the **`Pulse-unsigned.ipa`** artifact.
5. Move the IPA to your iPhone and install it with SideStore. SideStore re-signs it using your free Apple account and refreshes it.

Free Codemagic personal accounts currently include a limited monthly macOS minute allowance, so use builds deliberately rather than on every small edit.

## Optional GitHub Actions build

`.github/workflows/ios.yml` builds the same unsigned IPA. GitHub-hosted macOS runners are free for public repositories; private repositories may consume paid/included Actions minutes. Codemagic is the recommended free private-repo path.

## Project layout

```text
ios/                  native iPhone app
  Sources/            SwiftUI screens, player, playlists, downloads, library
  Engine/             youtubei.js-based YouTube Music engine and bridge
  Tests/              unit tests
  project.yml         XcodeGen project definition
codemagic.yaml        free cloud-Mac unsigned IPA build
.github/workflows/    optional GitHub Actions build
```

## Attribution

Pulse is adapted from the MIT-licensed [AbinGanlary/yt-music](https://github.com/AbinGanlary/yt-music) project. The upstream copyright notice is retained in `LICENSE`. The bundled `youtubei.js` is also MIT-licensed.
