from __future__ import annotations

import asyncio
import hashlib
import html
import json
import re
import secrets
import time
from contextlib import asynccontextmanager
from typing import Any
from urllib.parse import urlencode

from fastapi import Depends, FastAPI, Header, HTTPException, Request, status
from fastapi.responses import HTMLResponse, Response
from pydantic import BaseModel, Field

from .ask import ask_article
from .config import Settings
from .dedupe import compute_clusters
from .discovery import discover_feeds_by_topic, discover_similar_feeds
from .discussions import fetch_discussion
from .extractor import extract_full_text
from .following import check_followed_stories, follow_story_from_article, list_followed_stories
from .llm import LLMClient
from .notify import send_telegram_alert
from .storage import IntelligenceStore
from .sync_worker import background_sync_loop, html_to_plain_text, run_sync_cycle
from .triage import compute_triage_scores
from .watch import create_query, evaluate_watch_queries, list_watch_queries
from .x_feed import build_trending_x_items, get_x_config, get_x_learned_state, load_cached_x_items, render_x_rss, save_x_config
from .youtube import extract_video_id, get_or_build_youtube_summary, resolve_youtube_channel

settings = Settings.from_env()
store = IntelligenceStore(settings.db_path)
llm = LLMClient(settings)
_sync_lock = asyncio.Lock()


@asynccontextmanager
async def lifespan(_: FastAPI):
    task = asyncio.create_task(background_sync_loop(settings, store, llm, _sync_lock))
    yield
    task.cancel()
    try:
        await task
    except asyncio.CancelledError:
        pass


app = FastAPI(title="RSS Scroller Intelligence API", version="1.9.0", lifespan=lifespan)

ALLOWED_OPEN_ACTIONS = {"ask", "article", "story", "watch", "subscribe", "pair"}
ALLOWED_OPEN_PARAMS = {"entry_id", "q", "url", "story_id", "query_id", "code", "server"}
_PAIR_CODE_RE = re.compile(r"^[A-Za-z0-9_-]{8,128}$")
_pair_failures: dict[str, list[float]] = {}


def build_deep_link_url(action: str, params: dict[str, str]) -> str:
    safe_action = action.lower().strip()
    if safe_action not in ALLOWED_OPEN_ACTIONS:
        raise ValueError("Unsupported action")
    clean: dict[str, str] = {}
    for k, v in params.items():
        if k not in ALLOWED_OPEN_PARAMS:
            continue
        if k in ("entry_id", "story_id", "query_id"):
            if v.isdigit():
                clean[k] = v
        elif k == "url":
            if v.startswith(("http://", "https://")):
                clean[k] = v[:500]
        elif k == "server":
            if v.startswith(("http://", "https://")):
                clean[k] = v[:240]
        elif k == "code":
            if _PAIR_CODE_RE.match(v):
                clean[k] = v
        else:
            clean[k] = v[:240]
    qs = f"?{urlencode(clean)}" if clean else ""
    return f"rssscroller://{safe_action}{qs}"


@app.get("/open/{action}", response_class=HTMLResponse)
async def open_deep_link(action: str, request: Request) -> HTMLResponse:
    try:
        deep_url = build_deep_link_url(action, dict(request.query_params))
    except ValueError:
        raise HTTPException(status_code=404, detail="Unknown action")
    esc = html.escape(deep_url, quote=True)
    body = f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="refresh" content="0;url={esc}">
<title>Opening RSS Scroller…</title>
<style>
  body{{font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#16181A;color:#F1F3F5;display:flex;align-items:center;justify-content:center;min-height:100vh;margin:0;text-align:center;padding:24px}}
  a{{display:inline-block;margin-top:16px;padding:12px 24px;border-radius:999px;background:#2BB24C;color:#fff;text-decoration:none;font-weight:600}}
</style>
</head>
<body>
  <main>
    <h2>Opening RSS Scroller…</h2>
    <p>If the app didn’t open automatically, tap below.</p>
    <a href="{esc}">Open in RSS Scroller</a>
  </main>
  <script>window.location.href = {json.dumps(deep_url)};</script>
</body>
</html>"""
    return HTMLResponse(content=body)


def require_token(authorization: str | None = Header(default=None)) -> None:
    if not settings.api_token:
        return
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Missing bearer token")
    provided = authorization.removeprefix("Bearer ").strip()
    if provided != settings.api_token:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid bearer token")


@app.get("/health")
async def health() -> dict[str, Any]:
    return {
        "status": "ok",
        "llm_model": settings.llm_model,
        "embed_model": llm.embed_model,
        "chat_chain": llm.configured_chat_chain(tier="fast"),
        "smart_chat_chain": llm.configured_chat_chain(tier="smart"),
        "last_chat_backend": llm.last_chat_backend,
        "last_embed_backend": llm.last_embed_backend,
        "exa_enabled": bool(settings.exa_api_key),
        "x_enabled": bool(settings.x_bearer_token),
        "last_indexed_at": store.get_meta("last_indexed_at", ""),
        "articles_indexed": len(store.get_articles(limit=5000)),
    }


@app.get("/api/v1/intelligence/bundle", dependencies=[Depends(require_token)])
async def intelligence_bundle() -> dict[str, Any]:
    stories = list_followed_stories(store)
    updates = store.get_story_updates()
    queries = list_watch_queries(store)
    hits = store.get_watch_hits()
    return {
        "clusters": store.get_clusters(),
        "triage_scores": store.get_triage_scores(),
        "youtube_summaries": store.get_all_youtube_summaries(),
        "followed_stories": stories,
        "unread_story_updates": sum(1 for u in updates if not u["is_read"]),
        "watch_queries": queries,
        "watch_hits": hits,
        "unread_watch_hits": sum(1 for h in hits if not h["is_read"]),
        "hero_images": store.get_hero_images(limit=500),
        "last_indexed_at": store.get_meta("last_indexed_at", ""),
    }


class IngestArticle(BaseModel):
    id: int
    source_provider: str = "external"
    feed_id: int = 0
    feed_title: str = ""
    category_title: str = ""
    title: str
    url: str
    author: str = ""
    content_html: str = ""
    published_at: str = ""
    status: str = "unread"
    starred: bool = False
    reading_time: int = 1
    hero_image_url: str = ""


class IngestRequest(BaseModel):
    articles: list[IngestArticle]


@app.post("/api/v1/ingest", dependencies=[Depends(require_token)])
async def ingest(payload: IngestRequest) -> dict[str, Any]:
    rows = []
    for item in payload.articles:
        vid = extract_video_id(item.url)
        is_yt = vid is not None and ("youtube.com" in item.url.lower() or "youtu.be" in item.url.lower())
        rows.append(
            {
                **item.model_dump(),
                "plain_text": html_to_plain_text(item.content_html),
                "is_youtube": is_yt,
                "youtube_video_id": vid or "",
            }
        )
    async with _sync_lock:
        changed = store.upsert_articles(rows)
        result = await run_sync_cycle(settings, store, llm, pull_miniflux=False, run_slow_checks=False)
    result["ingested"] = len(rows)
    result["changed"] = len(changed)
    return result


@app.post("/api/v1/sync-now", dependencies=[Depends(require_token)])
async def sync_now() -> dict[str, Any]:
    async with _sync_lock:
        result = await run_sync_cycle(settings, store, llm, pull_miniflux=True, run_slow_checks=True)
        if result.get("pull_failed"):
            raise HTTPException(status_code=502, detail="Feed refresh failed. Indexed cached articles only.")
        return result


# Feature 1: Dedupe feedback
class DedupeFeedbackRequest(BaseModel):
    article_id: int
    other_article_id: int
    action: str = Field(pattern="^(split|merge)$")


@app.post("/api/v1/dedupe/feedback", dependencies=[Depends(require_token)])
async def dedupe_feedback(payload: DedupeFeedbackRequest) -> dict[str, Any]:
    kind = "cannot_link" if payload.action == "split" else "must_link"
    async with _sync_lock:
        store.add_cluster_constraint(payload.article_id, payload.other_article_id, kind)
        await compute_clusters(store, llm, compute_divergence=False)
        compute_triage_scores(store)
        return {"clusters": store.get_clusters()}


# Feature 2: Triage feedback
class TriageFeedbackRequest(BaseModel):
    article_id: int
    feed_id: int = 0
    event_type: str
    value: float = 1.0
    override_bucket: str | None = None


@app.post("/api/v1/triage/feedback", dependencies=[Depends(require_token)])
async def triage_feedback(payload: TriageFeedbackRequest) -> dict[str, Any]:
    fid = payload.feed_id
    if fid == 0:
        art = store.get_article(payload.article_id)
        if art:
            fid = int(art["feed_id"])
    store.add_feedback(payload.article_id, fid, payload.event_type, payload.value)
    if payload.override_bucket in ("must_read", "skim", "skip"):
        score = 92.0 if payload.override_bucket == "must_read" else (55.0 if payload.override_bucket == "skim" else 18.0)
        store.save_triage_scores(
            [
                {
                    "article_id": payload.article_id,
                    "bucket": payload.override_bucket,
                    "score": score,
                    "reason": "Adjusted by you · retraining future rankings",
                    "user_override": True,
                }
            ]
        )
    scores = compute_triage_scores(store)
    return {"triage_scores": scores}


# Feature 3: Story Following
class FollowStoryRequest(BaseModel):
    article_id: int
    track_web: bool = True


@app.get("/api/v1/stories", dependencies=[Depends(require_token)])
async def get_stories() -> list[dict[str, Any]]:
    return list_followed_stories(store)


@app.post("/api/v1/stories/follow", dependencies=[Depends(require_token)])
async def follow_story(payload: FollowStoryRequest) -> dict[str, Any]:
    try:
        story = await follow_story_from_article(store, llm, payload.article_id, track_web=payload.track_web)
        return story
    except ValueError as exc:
        raise HTTPException(status_code=404, detail=str(exc))


@app.post("/api/v1/stories/check", dependencies=[Depends(require_token)])
async def check_stories_now() -> dict[str, Any]:
    new_updates = await check_followed_stories(store, llm, exa_api_key=settings.exa_api_key)
    return {"new_updates": new_updates, "stories": list_followed_stories(store)}


@app.delete("/api/v1/stories/{story_id}", dependencies=[Depends(require_token)])
async def unfollow_story(story_id: int) -> dict[str, str]:
    store.delete_followed_story(story_id)
    return {"status": "deleted"}


class StoryUpdateFeedback(BaseModel):
    feedback: str = Field(pattern="^(material|not_material)$")


@app.post("/api/v1/stories/updates/{update_id}/feedback", dependencies=[Depends(require_token)])
async def story_update_feedback(update_id: int, payload: StoryUpdateFeedback) -> dict[str, str]:
    store.set_story_update_feedback(update_id, payload.feedback)
    return {"status": "recorded"}


# Feature 4: Ask the article / video
class AskRequest(BaseModel):
    entry_id: int | None = None
    question: str
    highlighted_passage: str = ""
    video_id: str = ""
    fallback_title: str = ""
    fallback_text: str = ""


@app.post("/api/v1/ask", dependencies=[Depends(require_token)])
async def ask(payload: AskRequest) -> dict[str, Any]:
    return await ask_article(
        store,
        llm,
        entry_id=payload.entry_id,
        question=payload.question,
        highlighted_passage=payload.highlighted_passage,
        video_id=payload.video_id,
        fallback_title=payload.fallback_title,
        fallback_text=payload.fallback_text,
    )


# Feature 5: Discovery
class SimilarFeedsRequest(BaseModel):
    feed_id: int | None = None
    feed_title: str = ""
    site_url: str = ""


@app.post("/api/v1/discover/similar", dependencies=[Depends(require_token)])
async def discover_similar(payload: SimilarFeedsRequest) -> list[dict[str, Any]]:
    return await discover_similar_feeds(
        store,
        llm,
        feed_id=payload.feed_id,
        feed_title=payload.feed_title,
        site_url=payload.site_url,
        exa_api_key=settings.exa_api_key,
    )


class TopicDiscoverRequest(BaseModel):
    topic: str


@app.post("/api/v1/discover/topic", dependencies=[Depends(require_token)])
async def discover_topic(payload: TopicDiscoverRequest) -> list[dict[str, Any]]:
    return await discover_feeds_by_topic(llm, payload.topic, exa_api_key=settings.exa_api_key)


# Feature 6: YouTube as feeds
class YouTubeResolveRequest(BaseModel):
    input: str


@app.post("/api/v1/youtube/resolve", dependencies=[Depends(require_token)])
async def youtube_resolve(payload: YouTubeResolveRequest) -> dict[str, str]:
    try:
        return await resolve_youtube_channel(payload.input)
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc))


@app.get("/api/v1/youtube/{video_id}", dependencies=[Depends(require_token)])
async def youtube_detail(video_id: str, title: str = "", channel_title: str = "", url: str = "", force: bool = False) -> dict[str, Any]:
    return await get_or_build_youtube_summary(
        store, llm, video_id, title=title, channel_title=channel_title, url=url, force=force
    )


@app.get("/api/v1/discussions", dependencies=[Depends(require_token)])
async def get_discussion(url: str = "", comments_url: str = "") -> dict[str, Any]:
    return await fetch_discussion(url=url, comments_url=comments_url)


@app.get("/api/v1/articles/{entry_id}/full-text", dependencies=[Depends(require_token)])
async def article_full_text(entry_id: int) -> dict[str, Any]:
    art = store.get_article(entry_id)
    if not art:
        raise HTTPException(status_code=404, detail="Article not found")
    url = str(art.get("url") or "")
    lower_url = url.lower()
    if any(host in lower_url for host in ("//x.com/", "//twitter.com/", "//www.x.com/", "//www.twitter.com/", "//youtube.com/", "//www.youtube.com/", "//youtu.be/")):
        return {"entry_id": entry_id, "plain_text": "", "extracted": False}
    existing_text = str(art.get("plain_text") or "")
    if not bool(art.get("full_text_fetched")) and url.startswith(("http://", "https://")):
        extracted = await extract_full_text(url, exa_api_key=settings.exa_api_key)
        if extracted:
            store.update_article_full_text(entry_id, extracted)
            if len(extracted) > len(existing_text) + 120:
                return {"entry_id": entry_id, "plain_text": extracted, "extracted": True}
    if bool(art.get("full_text_fetched")) and existing_text:
        return {"entry_id": entry_id, "plain_text": existing_text, "extracted": True}
    return {"entry_id": entry_id, "plain_text": "", "extracted": False}


@app.get("/api/v1/preferences", dependencies=[Depends(require_token)])
async def get_preferences() -> dict[str, Any]:
    return {"preferences": store.get_preferences()}


@app.put("/api/v1/preferences", dependencies=[Depends(require_token)])
async def put_preferences(payload: dict[str, Any]) -> dict[str, Any]:
    prefs = payload.get("preferences") if isinstance(payload.get("preferences"), dict) else payload
    if not isinstance(prefs, dict):
        raise HTTPException(status_code=400, detail="Expected preferences object")
    store.save_preferences(prefs)
    return {"status": "saved"}


@app.post("/api/v1/notifications/test", dependencies=[Depends(require_token)])
async def test_notification() -> dict[str, Any]:
    recent = store.get_articles(limit=1)
    sample = recent[0] if recent else None
    entry_id = int(sample["id"]) if sample else None
    title = str(sample["title"]) if sample else "RSS Scroller test alert"
    source_url = str(sample["url"]) if sample else ""
    sent = await send_telegram_alert(
        settings,
        kind="RSS Scroller Test",
        title=title,
        one_liner="Tap Ask AI below to jump straight into this article inside the app.",
        entry_id=entry_id,
        source_url=source_url,
        ask_prompt="Summarize the key points in 3 bullets.",
    )
    return {"sent": sent, "entry_id": entry_id}


# Trending AI on X RSS feed
@app.get("/x/feed.xml")
async def x_feed_xml() -> Response:
    items, _ = load_cached_x_items(store)
    self_url = f"{settings.public_base_url}/x/feed.xml" if settings.public_base_url else ""
    xml = render_x_rss(items, self_url=self_url)
    return Response(content=xml, media_type="application/rss+xml; charset=utf-8")


@app.post("/api/v1/x/refresh", dependencies=[Depends(require_token)])
async def x_refresh() -> dict[str, Any]:
    return await build_trending_x_items(settings, store, llm, force=True)


@app.get("/api/v1/x/config", dependencies=[Depends(require_token)])
async def x_get_config() -> dict[str, Any]:
    return get_x_config(settings, store)


@app.put("/api/v1/x/config", dependencies=[Depends(require_token)])
async def x_put_config(payload: dict[str, Any]) -> dict[str, Any]:
    save_x_config(store, payload)
    return get_x_config(settings, store)


@app.get("/api/v1/x/learned", dependencies=[Depends(require_token)])
async def x_learned_state() -> dict[str, Any]:
    return get_x_learned_state(settings, store)


# Feature 7: Watch queries
class WatchQueryCreate(BaseModel):
    query_text: str
    sensitivity: str = "balanced"
    include_web: bool = False


class WatchQueryPatch(BaseModel):
    sensitivity: str | None = None
    include_web: bool | None = None
    muted: bool | None = None


@app.get("/api/v1/watch-queries", dependencies=[Depends(require_token)])
async def get_watch_queries() -> dict[str, Any]:
    return {"queries": list_watch_queries(store), "hits": store.get_watch_hits()}


@app.post("/api/v1/watch-queries", dependencies=[Depends(require_token)])
async def post_watch_query(payload: WatchQueryCreate) -> dict[str, Any]:
    return await create_query(
        store, llm, query_text=payload.query_text, sensitivity=payload.sensitivity, include_web=payload.include_web
    )


@app.patch("/api/v1/watch-queries/{query_id}", dependencies=[Depends(require_token)])
async def patch_watch_query(query_id: int, payload: WatchQueryPatch) -> dict[str, Any]:
    updated = store.update_watch_query(
        query_id, sensitivity=payload.sensitivity, include_web=payload.include_web, muted=payload.muted
    )
    if not updated:
        raise HTTPException(status_code=404, detail="Watch query not found")
    return {"id": query_id, "status": "updated"}


@app.delete("/api/v1/watch-queries/{query_id}", dependencies=[Depends(require_token)])
async def remove_watch_query(query_id: int) -> dict[str, str]:
    store.delete_watch_query(query_id)
    return {"status": "deleted"}


@app.post("/api/v1/watch-queries/evaluate", dependencies=[Depends(require_token)])
async def evaluate_queries_now() -> dict[str, Any]:
    new_hits = await evaluate_watch_queries(store, llm, exa_api_key=settings.exa_api_key)
    return {"new_hits": new_hits, "hits": store.get_watch_hits()}


class PairCreateRequest(BaseModel):
    ttl_seconds: int = Field(default=600, ge=60, le=3600)


class PairRedeemRequest(BaseModel):
    code: str = Field(min_length=8, max_length=128)


class WatchHitFeedback(BaseModel):
    feedback: str = Field(pattern="^(good|not_a_match)$")


@app.post("/api/v1/pair/create", dependencies=[Depends(require_token)])
async def pair_create(payload: PairCreateRequest, request: Request) -> dict[str, Any]:
    raw_code = secrets.token_urlsafe(24)
    code_hash = hashlib.sha256(raw_code.encode("utf-8")).hexdigest()
    expires_epoch = store.create_pairing_code(code_hash, payload.ttl_seconds)
    server_url = (settings.public_base_url or str(request.base_url)).rstrip("/")
    deep_link = build_deep_link_url("pair", {"server": server_url, "code": raw_code})
    web_link = f"{server_url}/open/pair?{urlencode({'server': server_url, 'code': raw_code})}"
    return {
        "code": raw_code,
        "expires_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(expires_epoch)),
        "ttl_seconds": payload.ttl_seconds,
        "server_url": server_url,
        "deep_link": deep_link,
        "web_link": web_link,
    }


@app.post("/api/v1/pair/redeem")
async def pair_redeem(payload: PairRedeemRequest, request: Request) -> dict[str, Any]:
    forwarded = request.headers.get("X-Forwarded-For", "").split(",")[0].strip()
    client_ip = forwarded or (request.client.host if request.client else "unknown")
    now = time.time()
    recent_failures = [t for t in _pair_failures.get(client_ip, []) if now - t < 60.0]
    if len(recent_failures) >= 10:
        _pair_failures[client_ip] = recent_failures
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Too many failed pairing attempts. Please wait a minute and try again.",
        )

    if not settings.miniflux_api_key or not settings.api_token:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Server pairing credentials are not configured.",
        )

    code = payload.code.strip()
    if not _PAIR_CODE_RE.match(code):
        recent_failures.append(now)
        _pair_failures[client_ip] = recent_failures
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Pairing code is invalid, expired, or already used.",
        )

    code_hash = hashlib.sha256(code.encode("utf-8")).hexdigest()
    if not store.consume_pairing_code(code_hash):
        recent_failures.append(now)
        _pair_failures[client_ip] = recent_failures
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Pairing code is invalid, expired, or already used.",
        )

    _pair_failures.pop(client_ip, None)

    server_url = (settings.public_base_url or str(request.base_url)).rstrip("/")
    return {
        "provider": "miniflux",
        "auth_method": "apiKey",
        "server_url": server_url,
        "api_key": settings.miniflux_api_key,
        "ai_url": server_url,
        "ai_token": settings.api_token,
    }


@app.post("/api/v1/watch-queries/hits/{hit_id}/feedback", dependencies=[Depends(require_token)])
async def watch_hit_feedback(hit_id: int, payload: WatchHitFeedback) -> dict[str, Any]:
    hit = store.get_watch_hit(hit_id)
    if not hit:
        raise HTTPException(status_code=404, detail="Hit not found")
    store.set_watch_hit_feedback(hit_id, payload.feedback)
    query = store.get_watch_query(int(hit["query_id"]))
    if query:
        offset = float(query["threshold_offset"])
        negs = list(query["negative_examples"])
        if payload.feedback == "not_a_match":
            offset += 0.03
            negs.append(str(hit["article_title"]))
        else:
            offset -= 0.015
        store.update_watch_query(int(hit["query_id"]), threshold_offset=offset, negative_examples=negs)
    return {"status": "recorded"}
