from __future__ import annotations

import logging
import re

import httpx
from bs4 import BeautifulSoup

logger = logging.getLogger("rss-scroller-ai.extractor")

_HEADERS = {
    "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
    "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
    "Accept-Language": "en-US,en;q=0.9",
}


def _bs4_fallback(html: str) -> str:
    soup = BeautifulSoup(html, "lxml")
    for tag in soup(["script", "style", "noscript", "svg", "nav", "footer", "aside", "header", "form"]):
        tag.decompose()
    root = soup.find("article") or soup.find("main") or soup.body or soup
    paragraphs = [re.sub(r"\s+", " ", p.get_text(" ", strip=True)).strip() for p in root.find_all("p")]
    joined = "\n\n".join(p for p in paragraphs if len(p) >= 35)
    return joined[:18000]


def extract_text_from_html(html: str, url: str = "") -> str:
    if not html or len(html) < 120:
        return ""
    try:
        import trafilatura

        extracted = trafilatura.extract(
            html,
            url=url or None,
            include_comments=False,
            include_tables=True,
            favor_recall=True,
        )
        if extracted:
            cleaned = re.sub(r"\n{3,}", "\n\n", extracted).strip()
            if len(cleaned) >= 200:
                return cleaned[:18000]
    except Exception as exc:
        logger.debug("trafilatura failed for %s: %s", url, type(exc).__name__)
    return _bs4_fallback(html)


async def extract_full_text(url: str, timeout: float = 8.0) -> str:
    if not url or not url.startswith(("http://", "https://")):
        return ""
    lower = url.lower()
    if any(skip in lower for skip in ("youtube.com/", "youtu.be/", ".pdf", ".mp3", ".mp4", ".zip")):
        return ""
    try:
        async with httpx.AsyncClient(timeout=timeout, follow_redirects=True) as client:
            resp = await client.get(url, headers=_HEADERS)
            if resp.status_code >= 400:
                return ""
            ctype = resp.headers.get("content-type", "").lower()
            if "html" not in ctype and "text/" not in ctype:
                return ""
            return extract_text_from_html(resp.text[:500_000], url=str(resp.url))
    except Exception as exc:
        logger.debug("Full-text fetch failed for %s: %s", url, type(exc).__name__)
        return ""