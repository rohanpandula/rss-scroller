from __future__ import annotations

import asyncio
import logging
import re
import time
from typing import Any

import httpx
from bs4 import BeautifulSoup

from .config import Settings
from .dedupe import compute_clusters
from .extractor import extract_full_text, extract_og_image
from .following import check_followed_stories
from .llm import LLMClient
from .notify import send_telegram_alert
from .storage import IntelligenceStore
from .triage import compute_triage_scores
from .watch import evaluate_watch_queries
from .x_feed import build_trending_x_items
from .youtube import extract_video_id, get_or_build_youtube_summary, is_youtube_short_url

logger = logging.getLogger("rss-scroller-ai.sync")


SPONSOR_TITLE_PREFIX_TAG_RE = re.compile(
    r"^\s*[\(\[]\s*(?:sponsor(?:ed)?|ad|advert(?:isement)?|promoted|partner(?:ed)?(?:\s+content)?|paid\s+post)\s*[\)\]]",
    re.I,
)
SPONSOR_TITLE_COLON_RE = re.compile(
    r"^\s*(?:sponsor(?:ed)?|sponsored\s+post|partner\s+content|paid\s+post|advertisement)\s*[:\-–—]",
    re.I,
)
SPONSOR_TITLE_TRAILING_TAG_RE = re.compile(
    r"\s*[\(\[]\s*(?:sponsor(?:ed)?|ad|paid\s+post)\s*[\)\]]\s*$",
    re.I,
)
SPONSOR_URL_PATH_RE = re.compile(
    r"/(?:sponsor|sponsors|sponsored|sponsored-post|sponsored-content|paid-post|partner-content|advertorial)(?:/|$)",
    re.I,
)
SPONSOR_SHORT_DISCLOSURE_RE = re.compile(
    r"^(?:(?:my\s+)?thanks\s+to\s+.{1,80}\s+for\s+sponsoring\b|(?:this\s+week['’]s|today['’]s|our)\s+sponsor\b|sponsored\s+by\b)",
    re.I,
)


PODCAST_INDICATOR_RE = re.compile(
    r"^\s*[\(\[]\s*podcast\s*[\)\]]|/(?:podcast|podcasts|episodes?)(?:/|$)",
    re.I,
)


def is_sponsored_ad(title: str, url: str, plain_text: str = "") -> bool:
    t = str(title or "").strip()
    if t and (
        SPONSOR_TITLE_PREFIX_TAG_RE.search(t)
        or SPONSOR_TITLE_COLON_RE.search(t)
        or SPONSOR_TITLE_TRAILING_TAG_RE.search(t)
    ):
        return True
    u = str(url or "").strip()
    if u:
        if SPONSOR_URL_PATH_RE.search(u):
            return True
        if "sixcolors.com/feed-only/" in u.lower() and ("sponsor" in t.lower() or "sponsor" in (plain_text or "").lower()):
            return True
    is_podcast = bool(PODCAST_INDICATOR_RE.search(t) or PODCAST_INDICATOR_RE.search(u))
    p = str(plain_text or "").strip()
    if not is_podcast and p and len(p) < 900 and SPONSOR_SHORT_DISCLOSURE_RE.search(p):
        return True
    return False


def html_to_plain_text(html: str) -> str:
    if not html:
        return ""
    soup = BeautifulSoup(html, "lxml")
    for tag in soup(["script", "style", "noscript", "svg"]):
        tag.decompose()
    text = soup.get_text(" ", strip=True)
    return re.sub(r"\s+", " ", text).strip()


def extract_hero_image(html: str, enclosures: list[dict[str, Any]] | None = None) -> str:
    for enc in enclosures or []:
        mime = str(enc.get("mime_type") or "").lower()
        url = str(enc.get("url") or "")
        if mime.startswith("image/") and url.startswith(("http://", "https://")):
            return url
    if not html:
        return ""
    soup = BeautifulSoup(html, "lxml")
    for img in soup.find_all("img"):
        src = str(img.get("src") or img.get("data-src") or "")
        if src.startswith(("http://", "https://")) and not any(
            bad in src.lower() for bad in ("feedburner", "pixel", "1x1", "doubleclick", "gravatar")
        ):
            return src
    return ""


def normalize_miniflux_entry(entry: dict[str, Any]) -> dict[str, Any]:
    content_html = str(entry.get("content") or "")
    url = str(entry.get("url") or "")
    feed_obj = entry.get("feed") or {}
    cat_obj = feed_obj.get("category") or {}
    vid = extract_video_id(url)
    is_yt = vid is not None and ("youtube.com" in url.lower() or "youtu.be" in url.lower())
    hero = f"https://i.ytimg.com/vi/{vid}/hqdefault.jpg" if is_yt and vid else extract_hero_image(content_html, entry.get("enclosures"))
    return {
        "id": int(entry["id"]),
        "source_provider": "miniflux",
        "feed_id": int(entry.get("feed_id") or feed_obj.get("id") or 0),
        "feed_title": str(feed_obj.get("title") or ""),
        "category_title": str(cat_obj.get("title") or ""),
        "title": str(entry.get("title") or ""),
        "url": url,
        "author": str(entry.get("author") or ""),
        "content_html": content_html,
        "plain_text": html_to_plain_text(content_html),
        "published_at": str(entry.get("published_at") or ""),
        "status": str(entry.get("status") or "unread"),
        "starred": bool(entry.get("starred")),
        "reading_time": int(entry.get("reading_time") or 1),
        "hero_image_url": hero,
        "is_youtube": is_yt,
        "youtube_video_id": vid or "",
    }


async def run_sync_cycle(
    settings: Settings,
    store: IntelligenceStore,
    llm: LLMClient,
    *,
    pull_miniflux: bool = True,
    run_slow_checks: bool = True,
) -> dict[str, Any]:
    started = time.time()
    pulled = 0
    pull_failed = False

    if pull_miniflux and settings.miniflux_url and settings.miniflux_api_key:
        try:
            async with httpx.AsyncClient(timeout=20.0) as client:
                resp = await client.get(
                    f"{settings.miniflux_url}/v1/entries",
                    params={"order": "published_at", "direction": "desc", "limit": 250},
                    headers={"X-Auth-Token": settings.miniflux_api_key},
                )
                resp.raise_for_status()
                entries = resp.json().get("entries") or []
                normalized = [normalize_miniflux_entry(e) for e in entries]
                sponsored_unread_ids = [
                    int(a["id"])
                    for a in normalized
                    if a.get("status") == "unread" and is_sponsored_ad(a.get("title", ""), a.get("url", ""), a.get("plain_text", ""))
                ]
                if sponsored_unread_ids:
                    sponsored_set = set(sponsored_unread_ids)
                    for a in normalized:
                        if int(a["id"]) in sponsored_set:
                            a["status"] = "read"
                    try:
                        await client.put(
                            f"{settings.miniflux_url}/v1/entries",
                            json={"entry_ids": sponsored_unread_ids, "status": "read"},
                            headers={"X-Auth-Token": settings.miniflux_api_key},
                        )
                        logger.info("Auto-marked %d sponsored RSS entries read", len(sponsored_unread_ids))
                    except Exception as exc:
                        logger.warning("Could not mark sponsored entries read in Miniflux: %s", exc)
                store.upsert_articles(normalized)
                pulled = len(normalized)
        except Exception as exc:
            pull_failed = True
            logger.warning("Miniflux pull failed: %s", exc)

    # Enrich missing hero images (og:image / twitter:image) for HN and text-only feeds
    hero_images_enriched = 0
    if run_slow_checks:
        img_candidates = store.get_articles_needing_hero_image(limit=40)
        if img_candidates:
            img_sem = asyncio.Semaphore(8)

            async def _fetch_hero(art: dict[str, Any]) -> bool:
                async with img_sem:
                    hero_url = await extract_og_image(str(art.get("url") or ""))
                    return store.update_article_hero_image(int(art["id"]), hero_url)

            img_results = await asyncio.gather(*(_fetch_hero(a) for a in img_candidates), return_exceptions=True)
            hero_images_enriched = sum(1 for r in img_results if r is True)

    # Enrich snippet-only articles with trafilatura full-text extraction (up to 12 per pass)
    full_text_enriched = 0
    if run_slow_checks:
        candidates = store.get_articles_needing_full_text(limit=12, min_chars=450)
        if candidates:
            sem = asyncio.Semaphore(4)

            async def _enrich_one(art: dict[str, Any]) -> bool:
                async with sem:
                    text = await extract_full_text(str(art.get("url") or ""), exa_api_key=settings.exa_api_key)
                    return store.update_article_full_text(int(art["id"]), text)

            results = await asyncio.gather(*(_enrich_one(a) for a in candidates), return_exceptions=True)
            full_text_enriched = sum(1 for r in results if r is True)

    # Embed any articles missing vectors (or embedded with a different model / just enriched)
    missing = store.get_articles_missing_embeddings(limit=250, model=llm.embed_model)
    embedded_count = 0
    if missing:
        texts = [f"{a['title']}. {(a.get('plain_text') or '')[:1400]}" for a in missing]
        vecs = await llm.embed_texts(texts, batch_size=32)
        store.save_embeddings([(int(a["id"]), v, llm.embed_model) for a, v in zip(missing, vecs)])
        embedded_count = len(vecs)

    # Compute dedupe clusters + triage scores
    clusters = await compute_clusters(store, llm, max_articles=400, compute_divergence=run_slow_checks)
    triage = compute_triage_scores(store)

    # Enrich ONLY the 5 most recent YouTube entries; ignore Shorts and older backlog
    yt_built = 0
    if run_slow_checks:
        recent_yt = [
            a for a in store.get_articles(limit=200)
            if a.get("is_youtube") and a.get("youtube_video_id")
        ][:5]
        for a in recent_yt:
            vid = str(a["youtube_video_id"])
            url = str(a.get("url") or "")
            if store.get_youtube_cache(vid):
                continue
            if is_youtube_short_url(url):
                await get_or_build_youtube_summary(
                    store, llm, vid, title=a["title"], channel_title=a["feed_title"], url=url
                )
                continue
            if yt_built > 0:
                await asyncio.sleep(1.5)
            await get_or_build_youtube_summary(
                store,
                llm,
                vid,
                title=a["title"],
                channel_title=a["feed_title"],
                fallback_description=a.get("plain_text") or "",
                url=url,
            )
            yt_built += 1

    new_story_updates = await check_followed_stories(store, llm, exa_api_key=settings.exa_api_key) if run_slow_checks else []
    new_watch_hits = await evaluate_watch_queries(store, llm, exa_api_key=settings.exa_api_key) if run_slow_checks else []

    if run_slow_checks and settings.x_bearer_token:
        try:
            await build_trending_x_items(settings, store, llm, force=False)
        except Exception as exc:
            logger.warning("X feed refresh failed: %s", type(exc).__name__)

    # Send Telegram alerts with deep-links (capped at 5 per cycle)
    telegram_sent = 0
    if run_slow_checks and settings.telegram_bot_token and settings.telegram_chat_id:
        for upd in new_story_updates:
            if telegram_sent >= 5:
                break
            ok = await send_telegram_alert(
                settings,
                kind="Story Update",
                title=str(upd.get("article_title") or ""),
                one_liner=str(upd.get("summary_one_line") or ""),
                entry_id=int(upd["article_id"]) if upd.get("article_id") is not None else None,
                source_url=str(upd.get("article_url") or ""),
                ask_prompt="What materially changed in this story?",
            )
            if ok:
                telegram_sent += 1
        for hit in new_watch_hits:
            if telegram_sent >= 5:
                break
            ok = await send_telegram_alert(
                settings,
                kind="Watch Alert",
                title=str(hit.get("article_title") or ""),
                one_liner=str(hit.get("reason_one_line") or ""),
                entry_id=int(hit["article_id"]) if hit.get("article_id") is not None else None,
                source_url=str(hit.get("article_url") or ""),
                ask_prompt="Why does this matter and what are the key facts?",
            )
            if ok:
                telegram_sent += 1

    store.set_meta("last_indexed_at", time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()))
    elapsed = round(time.time() - started, 2)
    return {
        "pulled": pulled,
        "pull_failed": pull_failed,
        "hero_images_enriched": hero_images_enriched,
        "full_text_enriched": full_text_enriched,
        "embedded": embedded_count,
        "clusters": len(clusters),
        "triage_scored": len(triage),
        "youtube_summarized": yt_built,
        "new_story_updates": len(new_story_updates),
        "new_watch_hits": len(new_watch_hits),
        "telegram_sent": telegram_sent,
        "elapsed_seconds": elapsed,
    }


async def background_sync_loop(settings: Settings, store: IntelligenceStore, llm: LLMClient, lock: asyncio.Lock) -> None:
    await asyncio.sleep(2.0)
    while True:
        try:
            async with lock:
                summary = await run_sync_cycle(settings, store, llm, pull_miniflux=True, run_slow_checks=True)
            logger.info("Sync cycle done: %s", summary)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            logger.exception("Sync loop error: %s", exc)
        await asyncio.sleep(settings.sync_interval_seconds)
