# RSS Scroller setup and reference

[Overview](README.md) · [Server](#start-the-server) · [Apple devices](#iphone-iphone-duo-ipad-and-mac) · [TestFlight](#testflight-and-macos-builds) · [Tests](#development-and-tests)

## Start the server

RSS Scroller works standalone in Demo Mode or against Feedly / Inoreader, and pairs best with the bundled self-hosted **Miniflux + `rss-scroller-ai`** stack in `server/`.

### Prerequisites
- Docker with Compose v2
- [Ollama](https://ollama.com/) running on the host (or any OpenAI-compatible endpoint via `LLM_PROVIDER=openai`)
- Pull a chat model and embedding model:

```sh
ollama pull qwen3.5:9b
ollama pull nomic-embed-text
```

### Boot Miniflux + `rss-scroller-ai`

```sh
cd server
cp .env.example .env
# Generate random secrets for POSTGRES_PASSWORD, MINIFLUX_ADMIN_PASSWORD, RSS_SCROLLER_AI_TOKEN:
# openssl rand -hex 24
docker compose up -d --build
```

1. Open `http://127.0.0.1:8195` and sign in with `MINIFLUX_ADMIN_USER` / `MINIFLUX_ADMIN_PASSWORD`.
2. In Miniflux **Settings → API Keys**, create a key and place it in `server/.env` as `MINIFLUX_API_KEY`.
3. Restart the AI sidecar so it begins indexing:

```sh
docker compose up -d rss-scroller-ai
```

### Privacy & networking
- `miniflux-db` runs on an `internal: true` Docker bridge with zero egress and zero host ports.
- `miniflux` and `rss-scroller-ai` bind to `127.0.0.1` by default. Never expose them directly to the public internet without HTTPS and authentication (Tailscale, WireGuard, or a reverse proxy).
- Secrets stay in `.env`, `Config/Local.xcconfig`, and the Apple Keychain — never commit them to Git.

## iPhone, iPhone Duo, iPad and Mac

Open `RSSScroller.xcodeproj` (generated via `xcodegen generate` from the single multiplatform `project.yml` target).

### Local Xcode defaults (optional)
Copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` (gitignored) to prefill your signing team and home server URLs:

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
PRODUCT_BUNDLE_IDENTIFIER = com.example.rssscroller
DEFAULT_RSS_URL = http:/$()/192.168.1.10:8195
DEFAULT_AI_URL = http:/$()/192.168.1.10:8196
```

`Info.plist` enables `NSAllowsLocalNetworking` so plain-HTTP LAN servers work cleanly on device without weakening internet App Transport Security.

### Adaptive layouts
- **iPhone (compact):** Single dense stream with interactive left-edge slide-out drawer (no bottom tab bar) and floating Liquid Glass bottom reader pill.
- **iPhone Duo:** Live `UIHingeInteraction` tracking under `#available(iOS 27.1, *)` adapts smoothly across **Cover** (trailing 44pt Liquid Glass quick rail), **Unfolded** (book split with `24pt` physical hinge gutter), and **Tabletop** (top viewer + bottom control deck). Inspect live status under **Settings → Display Posture**.
- **iPad 11":** Portrait (`834×1194`) runs 2-column stream + inline reader with slide-over drawer; landscape (`1194×834`) expands to persistent 3-column sidebar + stream + reader.
- **macOS 15+:** Native sandboxed desktop window (`1280×840` default) with full menu bar commands, `⌘,` Settings scene, Force Touch haptics, and in-app web sheet.

## TestFlight and macOS builds

```sh
# iOS / iPhone Duo / iPad Release archive + TestFlight upload
UPLOAD_TESTFLIGHT=1 ./scripts/archive-testflight.sh

# macOS Release archive
TARGET_PLATFORM=macos ./scripts/archive-testflight.sh
```

Or open `RSSScroller.xcodeproj` in Xcode, pick **Any iOS Device (arm64)** (or **My Mac**), and choose **Product → Archive → Distribute App**.

## Development and tests

```sh
# Regenerate Xcode project after editing project.yml or adding files
xcodegen generate

# Pure Swift 6 core package tests (parser, clients, pagination, Duo/iPad/macOS layout metrics, cache)
cd Packages/RSSScrollerCore && swift test

# Python intelligence sidecar tests
cd server/rss-scroller-ai && python3 -m pytest -q
```
