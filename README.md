[![RSS Scroller — Clear 200 unread in two minutes. Keep the five that matter.](docs/rss-scroller.svg)](https://github.com/rohanpandula/rss-scroller)

**RSS Scroller is a fast, dense RSS reader — one SwiftUI codebase for iPhone, iPhone Duo, 11-inch iPad and Mac.** Connect Miniflux, Feedly, Inoreader or OPML, and optionally pair it with a small self-hosted intelligence service (`rss-scroller-ai`) so duplicates collapse, noise drops to the bottom and every answer cites your actual feeds.

**[Try demo mode](#try-it-before-connecting-anything)** &nbsp; · &nbsp; **[Run the server](SETUP.md)** &nbsp; · &nbsp; [iPhone Duo, iPad & Mac](SETUP.md#iphone-iphone-duo-ipad-and-mac) &nbsp; · &nbsp; [Design](DESIGN.md) &nbsp; · &nbsp; [Intelligence API](API.md)

- **200 unread in two minutes?** Open **Triage**. Unread stories are pre-sorted into **Must Read**, **Skim** and **Skip** with a one-line reason. Swipe right to save, left to skip, up to mark read — or tap **Clear Skip** once.
- **Five outlets writing up the same launch?** Cross-feed deduplication collapses them into one card marked **N sources** with the most complete version on top. Tap to expand all versions, split a bad cluster in one tap, and read a one-line note when numbers or quotes materially disagree.
- **Following a developing story?** Tap the pin inside any article. RSS Scroller watches your feeds (and optionally the open web) and adds a single-line timeline entry only when something materially changes.
- **Long YouTube essay in your queue?** Subscribe to `@handles`, channel URLs or video URLs like ordinary RSS feeds. Each row shows the thumbnail, duration and a 2–3 line transcript summary. Watch inline or ask questions straight against the transcript.
- **Tracking a narrow topic?** Create plain-English **Watch Queries** with per-query sensitivity (`Strict`, `Balanced`, `Broad`). Alerts fire on semantic relevance, explain why they matched in one line, and let you mute or reject false hits to tighten the threshold.

## How one morning pass works

Every intelligence judgment stays invisible until it earns the space: no floating chat bubbles, no branded sparkles, just a faster list where every call is explained in one line and fixed with one tap.

1. **Scan the stack.** Paged Stack mode snaps cleanly to whole headline or card boundaries (2.5D card peel) and marks passed pages read as you flip. Pull down on Page 1 to refresh; pull up past the last page to mark everything read.
2. **Clear the clutter.** Multi-source stories appear once as **3 sources**. When you open the best copy, **Ask** stays tucked in the toolbar. Long-press any paragraph to quote it and ask *"Is this claim sourced?"*, *"What's the counterargument?"* or *"What do my other feeds say?"* — answers cite both the article and matching stories across your feeds.
3. **Train without thinking.** Opens, finishes, dwell time, saves, skips and one-tap **Must Read / Skim / Skip** overrides feed directly back into tomorrow's ranking.

| Capability | What you see | One-tap correction |
| --- | --- | --- |
| **Dedupe** | `N sources` pill + optional `Differs:` note | **Split** separates a mis-grouped article and stores a `cannot_link` rule |
| **Triage** | `MUST READ` / `SKIM` / `SKIP` + 1-line reason | Override pill immediately pins the bucket and retrains your preference vector |
| **Story Following** | Chronological 1-line change log | **Not material** hides the update and teaches the materiality filter |
| **Ask the Article** | Answer + quoted article text + feed links | Strictly grounded; says so when the article lacks evidence |
| **Discovery** | Verified indie blogs & newsletters + 1-line reason | One-tap **Follow** into any category (or search by plain-English topic) |
| **YouTube as Feeds** | Thumbnail, duration badge & 2–3 line summary | Embedded player, **Open in YouTube**, timestamped transcript & **Ask the Video** |
| **Watch Queries** | Semantic match + 1-line reason | **Good** / **Not a match** adjusts per-query threshold offset |

## One codebase across four Apple screens

RSS Scroller builds from **one multiplatform SwiftUI target** (`RSSScroller`) with zero duplicated app projects to maintain.

| Device | Layout | Highlights |
| --- | --- | --- |
| **iPhone** | Single stream + left slide-out drawer | Zero bottom tab bar, Paged Stack scrolling, 3-stage swipe gestures, floating Liquid Glass action pill |
| **iPhone Duo** | Hardware hinge-aware (`UIHingeInteraction` on iOS 27.1+) | **Cover:** trailing 44pt Liquid Glass quick rail. **Unfolded:** exact fold-aligned book split with a `24pt` crease gutter. **Tabletop:** top viewer + bottom desk control deck |
| **iPad 11"** | Portrait 2-col / Landscape 3-col | **Portrait (`834×1194`):** stream + inline reader. **Landscape (`1194×834`):** persistent sidebar + stream + reader. Slide Over collapses cleanly to single stream |
| **macOS 15+** | Native 3-column desktop window | Menu bar commands (`⌘N`, `⌘R`, `⌘T`, `⌘1–4`, `J`/`K`/`M`/`S`), `⌘,` Settings scene, in-app web sheet, Force Touch haptics, App Sandbox |

## Try it before connecting anything

| | Demo Mode | Self-Hosted Server (`server/`) | Feedly / Inoreader |
| --- | --- | --- | --- |
| **Where it runs** | On-device only | Your Mac, Linux box or Unraid via Docker | Existing cloud account |
| **Core reading** | Paged Stack, 4 views, themes, local dedupe & triage | Full sync, OPML, mobilizer, favicons | Syncs folders, counts, read & saved state |
| **All 7 AI features** | Local dedupe & heuristic triage fallback | Full Ollama embeddings, Q&A, following, discovery, YouTube & alerts | Works too — client ingests articles to your AI sidecar |
| **How to start** | Tap **Explore Offline Demo Mode** | `cd server && docker compose up -d --build` | Paste developer/OAuth token in Setup |

## Run the server locally

With Docker and [Ollama](https://ollama.com/) (`qwen3.5:9b` and `nomic-embed-text`):

```sh
git clone https://github.com/rohanpandula/rss-scroller.git
cd rss-scroller/server
cp .env.example .env
# Edit .env with random secrets (openssl rand -hex 24)
docker compose up -d --build
```

Both services bind strictly to loopback (`127.0.0.1:8195` for Miniflux and `127.0.0.1:8196` for `rss-scroller-ai`). PostgreSQL sits on an internal-only Docker network with zero egress or host ports. Put your own reverse proxy or VPN in front before reaching them from your phone. `rss-scroller-ai` supports tiered LLM routing (`ai.local` → Mixlayer / Vercel AI Gateway → Ollama) with automatic failover and a 3-tier YouTube transcript extractor (`youtube-transcript-api` → `yt-dlp` JSON3 → description).

RSS Scroller is an independent project with no affiliation with Feedly, Inoreader or YouTube.

[Setup & TestFlight](SETUP.md) · [Design tokens & HIG](DESIGN.md) · [Intelligence API](API.md) · [Local Xcode config](Config/Local.xcconfig.example)
