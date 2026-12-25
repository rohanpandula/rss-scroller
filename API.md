# RSS Scroller Intelligence API (`rss-scroller-ai`)

All `/api/v1/*` routes require `Authorization: Bearer <RSS_SCROLLER_AI_TOKEN>`. `GET /health` is public for container healthchecks.

## Status & Sync
- `GET /health` — Server status, configured `chat_chain` / `smart_chat_chain`, `last_chat_backend`, `last_embed_backend`, active `embed_model`, `last_indexed_at`, and indexed article count.
- `GET /api/v1/intelligence/bundle` — Single fast snapshot containing `clusters`, `triage_scores`, `youtube_summaries`, `followed_stories`, `unread_story_updates`, `watch_queries`, `watch_hits`, `unread_watch_hits`, and `last_indexed_at`.
- `POST /api/v1/ingest` — Push external Feedly/Inoreader articles for embedding, clustering, and triage.
- `POST /api/v1/sync-now` — Trigger an immediate Miniflux pull, embedding, dedupe, triage, YouTube summary, story-follow, and watch-query cycle.

## Feature Endpoints
| Feature | Endpoint | Purpose |
| --- | --- | --- |
| **1. Dedupe** | `POST /api/v1/dedupe/feedback` | `{ article_id, other_article_id, action: "split" \| "merge" }` — stores constraint and re-clusters |
| **2. Triage** | `POST /api/v1/triage/feedback` | `{ article_id, feed_id, event_type, value?, override_bucket? }` — logs signal & recomputes rankings |
| **3. Following** | `GET /api/v1/stories` | List followed stories and chronological updates |
| | `POST /api/v1/stories/follow` | `{ article_id, track_web }` — extract baseline facts & follow |
| | `POST /api/v1/stories/check` | Run materiality-gated update check now |
| | `DELETE /api/v1/stories/{id}` | Unfollow a story |
| | `POST /api/v1/stories/updates/{id}/feedback` | `{ feedback: "material" \| "not_material" }` |
| **4. Ask** | `POST /api/v1/ask` | `{ entry_id?, question, highlighted_passage?, video_id? }` — grounded answer + article & corpus citations |
| **5. Discovery** | `POST /api/v1/discover/similar` | `{ feed_id?, feed_title?, site_url? }` — live-probed similar indie blogs & newsletters |
| | `POST /api/v1/discover/topic` | `{ topic }` — plain-English topic discovery with live RSS/Atom verification |
| **6. YouTube** | `POST /api/v1/youtube/resolve` | `{ input }` — `@handle`, channel URL, or video URL → Atom feed URL |
| | `GET /api/v1/youtube/{video_id}` | Duration, 2–3 line transcript summary (`youtube-transcript-api` → `yt-dlp` JSON3 fallback → description) & timestamped segments; long videos use chunked embedding retrieval in `/ask` |
| **7. Watch Queries** | `GET / POST /api/v1/watch-queries` | List or create semantic alert (`strict` / `balanced` / `broad`, `include_web`) |
| | `PATCH / DELETE /api/v1/watch-queries/{id}` | Tune sensitivity, mute/unmute, or delete |
| | `POST /api/v1/watch-queries/evaluate` | Evaluate active watch queries immediately |
| | `POST /api/v1/watch-queries/hits/{id}/feedback` | `{ feedback: "good" \| "not_a_match" }` — tunes `threshold_offset` |

## Cross-Device Sync, Full-Text & Deep-Links
- `GET / PUT /api/v1/preferences` — Sync `ReaderPreferences` across iPhone, iPhone Duo, iPad, and Mac.
- `GET /api/v1/articles/{entry_id}/full-text` — On-demand `trafilatura` full-text extraction for snippet-only feeds.
- `POST /api/v1/notifications/test` — Send a test Telegram alert with `Ask AI` and `Open` deep-link buttons.
- `GET /open/{action}` — Public HTML redirector (`ask`, `article`, `story`, `watch`, `subscribe`) that launches `rssscroller://...`.
