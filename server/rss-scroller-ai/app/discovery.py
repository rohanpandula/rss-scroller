from __future__ import annotations

import asyncio
from typing import Any
from urllib.parse import urljoin, urlparse

import feedparser
import httpx
from bs4 import BeautifulSoup

from .exa_client import exa_find_similar, exa_search
from .llm import LLMClient
from .storage import IntelligenceStore

COMMON_FEED_PATHS = ["/feed", "/rss", "/feed.xml", "/rss.xml", "/atom.xml", "/index.xml"]


async def _probe_feed_url(client: httpx.AsyncClient, url: str) -> tuple[str, str] | None:
    try:
        resp = await client.get(url, headers={"User-Agent": "RSSScrollerAI/1.1"})
        if resp.status_code >= 400:
            return None
        ctype = resp.headers.get("content-type", "").lower()
        body = resp.text[:65536]
        if any(tok in ctype for tok in ("xml", "rss", "atom")) or body.lstrip().startswith(("<?xml", "<rss", "<feed")):
            parsed = feedparser.parse(body)
            if parsed.entries:
                title = str(parsed.feed.get("title") or "").strip()
                return (str(resp.url), title)
        if "html" in ctype or "<html" in body.lower():
            soup = BeautifulSoup(body, "lxml")
            for link in soup.find_all("link", rel=True):
                rels = [r.lower() for r in (link.get("rel") or [])]
                ltype = (link.get("type") or "").lower()
                if "alternate" in rels and any(t in ltype for t in ("rss", "atom", "xml")):
                    href = link.get("href")
                    if href:
                        abs_url = urljoin(str(resp.url), href)
                        sub = await _probe_feed_url(client, abs_url)
                        if sub:
                            return sub
            parsed_url = urlparse(str(resp.url))
            origin = f"{parsed_url.scheme}://{parsed_url.netloc}"
            for suffix in COMMON_FEED_PATHS[:3]:
                cand = origin + suffix
                r2 = await client.get(cand, headers={"User-Agent": "RSSScrollerAI/1.1"})
                if r2.status_code < 400 and r2.text.lstrip()[:200].find("<") != -1:
                    parsed = feedparser.parse(r2.text[:65536])
                    if parsed.entries:
                        return (str(r2.url), str(parsed.feed.get("title") or "").strip())
    except Exception:
        return None
    return None


async def _verify_recommendations(candidates: list[dict[str, Any]], max_results: int = 8) -> list[dict[str, Any]]:
    async def _probe_candidate(client: httpx.AsyncClient, cand: dict[str, Any]) -> tuple[str, str] | None:
        urls_to_try = []
        for k in ("feed_url", "site_url", "url"):
            u = str(cand.get(k) or "").strip()
            if u.startswith(("http://", "https://")) and u not in urls_to_try:
                urls_to_try.append(u)
        for u in urls_to_try:
            res = await _probe_feed_url(client, u)
            if res:
                return res
        return None

    async with httpx.AsyncClient(timeout=6.0, follow_redirects=True) as client:
        valid = [c for c in candidates[:12] if any(str(c.get(k) or "").startswith(("http://", "https://")) for k in ("feed_url", "site_url", "url"))]
        results = await asyncio.gather(*(_probe_candidate(client, c) for c in valid), return_exceptions=True)

    verified: list[dict[str, Any]] = []
    seen: set[str] = set()
    for cand, res in zip(valid, results):
        if isinstance(res, tuple):
            live_url, live_title = res
            if live_url in seen:
                continue
            seen.add(live_url)
            verified.append(
                {
                    "title": live_title or str(cand.get("title") or live_url),
                    "feed_url": live_url,
                    "site_url": str(cand.get("site_url") or cand.get("url") or live_url),
                    "reason": str(cand.get("reason") or "Recommended niche source").strip()[:140],
                    "verified": True,
                }
            )
            if len(verified) >= max_results:
                break
    return verified


def _origin_url(raw_url: str) -> str:
    p = urlparse(raw_url)
    if p.scheme not in ("http", "https") or not p.netloc:
        return ""
    return f"{p.scheme}://{p.netloc}"


def _exa_results_to_candidates(results: list[dict[str, Any]], reason: str) -> list[dict[str, Any]]:
    seen: set[str] = set()
    out: list[dict[str, Any]] = []
    for r in results:
        raw_url = str(r.get("url") or "")
        origin = _origin_url(raw_url)
        if not origin or origin in seen:
            continue
        seen.add(origin)
        title = str(r.get("title") or "").strip() or urlparse(origin).netloc
        out.append(
            {
                "title": title[:80],
                "site_url": origin,
                "feed_url": raw_url,
                "reason": reason,
            }
        )
    return out


async def discover_similar_feeds(
    store: IntelligenceStore,
    llm: LLMClient,
    *,
    feed_id: int | None = None,
    feed_title: str = "",
    site_url: str = "",
    exa_api_key: str = "",
) -> list[dict[str, Any]]:
    sample_titles: list[str] = []
    if feed_id is not None:
        recent = store.get_articles(feed_id=feed_id, limit=8)
        sample_titles = [a["title"] for a in recent]
        if not feed_title and recent:
            feed_title = str(recent[0].get("feed_title") or "")

    exa_candidates: list[dict[str, Any]] = []
    if exa_api_key and site_url.startswith(("http://", "https://")):
        sim_results = await exa_find_similar(exa_api_key, site_url, num_results=10)
        exa_candidates = _exa_results_to_candidates(sim_results, f"Similar to {feed_title or urlparse(site_url).netloc}")

    samples = "\n".join(f"- {t}" for t in sample_titles) if sample_titles else "(no cached titles)"
    prompt = (
        f"Source feed: {feed_title} ({site_url})\n"
        f"Recent headlines:\n{samples}\n\n"
        "Recommend 10 SIMILAR RSS/Atom feeds — prioritize independent blogs, niche Substacks/newsletters, "
        "specialist enthusiasts, and thoughtful personal sites rather than only giant mainstream outlets. "
        "Use real URLs you are confident exist.\n"
        'Return JSON: {"feeds": [{"title": "...", "site_url": "https://...", "feed_url": "https://...", "reason": "<one crisp line why it is similar>"}]}'
    )
    try:
        data = await llm.chat_json(
            "You are a deeply read curator of independent blogs, newsletters, and niche RSS feeds.",
            prompt,
            max_tokens=900,
            temperature=0.35,
            tier="smart",
        )
        llm_candidates = data.get("feeds") or data.get("items") or []
    except Exception:
        llm_candidates = []
    if not isinstance(llm_candidates, list):
        llm_candidates = []
    merged = exa_candidates + [c for c in llm_candidates if isinstance(c, dict)]
    return await _verify_recommendations(merged)


async def discover_feeds_by_topic(llm: LLMClient, topic: str, exa_api_key: str = "") -> list[dict[str, Any]]:
    exa_candidates: list[dict[str, Any]] = []
    if exa_api_key:
        personal, blogs = await asyncio.gather(
            exa_search(exa_api_key, topic, category="personal site", num_results=8, include_text=False),
            exa_search(exa_api_key, f"{topic} blog newsletter", num_results=6, include_text=False),
        )
        exa_candidates = _exa_results_to_candidates(personal + blogs, f"Covers {topic} from an independent source")

    prompt = (
        f"Topic: {topic}\n\n"
        "Find 10 of the best RSS/Atom feeds covering this topic — mix authoritative specialist publications "
        "with independent blogs and niche newsletters (Substack, personal sites, enthusiast magazines). "
        "Use real URLs you are confident exist.\n"
        'Return JSON: {"feeds": [{"title": "...", "site_url": "https://...", "feed_url": "https://...", "reason": "<one crisp line why it covers this topic well>"}]}'
    )
    try:
        data = await llm.chat_json(
            "You are a deeply read curator of independent blogs, newsletters, and niche RSS feeds.",
            prompt,
            max_tokens=900,
            temperature=0.3,
            tier="smart",
        )
        llm_candidates = data.get("feeds") or data.get("items") or []
    except Exception:
        llm_candidates = []
    if not isinstance(llm_candidates, list):
        llm_candidates = []
    merged = exa_candidates + [c for c in llm_candidates if isinstance(c, dict)]
    return await _verify_recommendations(merged)
