from __future__ import annotations

import datetime as dt
import logging
from typing import Any

import httpx

logger = logging.getLogger("rss-scroller-ai.exa")
EXA_BASE = "https://api.exa.ai"


def _headers(api_key: str) -> dict[str, str]:
    return {
        "x-api-key": api_key,
        "Content-Type": "application/json",
        "User-Agent": "RSSScrollerAI/1.3",
    }


async def exa_search(
    api_key: str,
    query: str,
    *,
    category: str | None = None,
    num_results: int = 8,
    days_back: int | None = None,
    include_text: bool = True,
    max_chars: int = 1200,
    timeout: float = 12.0,
) -> list[dict[str, Any]]:
    if not api_key or not query.strip():
        return []
    body: dict[str, Any] = {
        "query": query.strip(),
        "numResults": max(1, min(20, num_results)),
    }
    if category:
        body["category"] = category
    if days_back is not None and days_back > 0:
        since = (dt.datetime.now(dt.timezone.utc) - dt.timedelta(days=days_back)).strftime("%Y-%m-%dT%H:%M:%SZ")
        body["startPublishedDate"] = since
    if include_text:
        body["contents"] = {"text": {"maxCharacters": max_chars}}
    try:
        async with httpx.AsyncClient(timeout=timeout) as client:
            resp = await client.post(f"{EXA_BASE}/search", headers=_headers(api_key), json=body)
            if resp.status_code >= 400:
                logger.warning("Exa search HTTP %s", resp.status_code)
                return []
            results = resp.json().get("results") or []
            return [r for r in results if isinstance(r, dict) and r.get("url")]
    except Exception as exc:
        logger.warning("Exa search failed: %s", type(exc).__name__)
        return []


async def exa_find_similar(
    api_key: str,
    url: str,
    *,
    num_results: int = 10,
    timeout: float = 12.0,
) -> list[dict[str, Any]]:
    if not api_key or not url.startswith(("http://", "https://")):
        return []
    body = {
        "url": url,
        "numResults": max(1, min(20, num_results)),
    }
    try:
        async with httpx.AsyncClient(timeout=timeout) as client:
            resp = await client.post(f"{EXA_BASE}/findSimilar", headers=_headers(api_key), json=body)
            if resp.status_code >= 400:
                logger.warning("Exa findSimilar HTTP %s", resp.status_code)
                return []
            results = resp.json().get("results") or []
            return [r for r in results if isinstance(r, dict) and r.get("url")]
    except Exception as exc:
        logger.warning("Exa findSimilar failed: %s", type(exc).__name__)
        return []


async def exa_get_contents(
    api_key: str,
    urls: list[str],
    *,
    max_chars: int = 16000,
    timeout: float = 12.0,
) -> dict[str, str]:
    clean_urls = [u for u in urls if u and u.startswith(("http://", "https://"))]
    if not api_key or not clean_urls:
        return {}
    body = {
        "urls": clean_urls[:10],
        "text": {"maxCharacters": max_chars},
    }
    try:
        async with httpx.AsyncClient(timeout=timeout) as client:
            resp = await client.post(f"{EXA_BASE}/contents", headers=_headers(api_key), json=body)
            if resp.status_code >= 400:
                logger.warning("Exa contents HTTP %s", resp.status_code)
                return {}
            out: dict[str, str] = {}
            for r in resp.json().get("results") or []:
                if isinstance(r, dict) and r.get("url") and r.get("text"):
                    out[str(r["url"])] = str(r["text"]).strip()
            return out
    except Exception as exc:
        logger.warning("Exa contents failed: %s", type(exc).__name__)
        return {}