from __future__ import annotations

import logging
import re
from urllib.parse import urljoin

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


_BAD_IMAGE_SUBSTRINGS = (
    "favicon",
    "pixel",
    "1x1",
    "spacer",
    "doubleclick",
    "feedburner",
    "gravatar",
    "statcounter",
    "analytics",
    ".ico",
    ".svg",
)


def extract_og_image_from_html(html: str, base_url: str = "") -> str:
    if not html:
        return ""
    soup = BeautifulSoup(html, "lxml")
    candidates: list[str] = []
    for attr, val in (
        ("property", "og:image:secure_url"),
        ("property", "og:image"),
        ("name", "twitter:image"),
        ("name", "twitter:image:src"),
        ("property", "twitter:image"),
    ):
        for tag in soup.find_all("meta", attrs={attr: val}):
            content = str(tag.get("content") or "").strip()
            if content:
                candidates.append(content)
    for link in soup.find_all("link", rel=lambda v: v and "image_src" in ([v] if isinstance(v, str) else v)):
        href = str(link.get("href") or "").strip()
        if href:
            candidates.append(href)

    for raw in candidates:
        if raw.lower().startswith("data:"):
            continue
        resolved = urljoin(base_url, raw) if base_url else raw
        if resolved.startswith("//"):
            resolved = "https:" + resolved
        if resolved.startswith("http://"):
            resolved = "https://" + resolved[len("http://"):]
        if not resolved.startswith("https://"):
            continue
        lower = resolved.lower()
        if any(bad in lower for bad in _BAD_IMAGE_SUBSTRINGS):
            continue
        return resolved
    return ""


async def extract_og_image(url: str, timeout: float = 6.0) -> str:
    if not url or not url.startswith(("http://", "https://")):
        return ""
    lower = url.lower()
    if any(
        skip in lower
        for skip in (
            "news.ycombinator.com/item",
            "x.com/",
            "twitter.com/",
            "youtube.com/",
            "youtu.be/",
            ".pdf",
            ".zip",
            ".mp4",
            ".mp3",
        )
    ):
        return ""
    try:
        async with httpx.AsyncClient(timeout=timeout, follow_redirects=True) as client:
            async with client.stream("GET", url, headers=_HEADERS) as resp:
                if resp.status_code >= 400:
                    return ""
                ctype = resp.headers.get("content-type", "").lower()
                if "html" not in ctype and "text/" not in ctype:
                    return ""
                chunks: list[bytes] = []
                total = 0
                async for chunk in resp.aiter_bytes():
                    chunks.append(chunk)
                    total += len(chunk)
                    if total >= 65536:
                        break
                raw_html = b"".join(chunks).decode("utf-8", errors="ignore")
                return extract_og_image_from_html(raw_html, base_url=str(resp.url))
    except Exception as exc:
        logger.debug("og:image fetch failed for %s: %s", url, type(exc).__name__)
        return ""


async def extract_full_text(url: str, timeout: float = 8.0, exa_api_key: str = "") -> str:
    if not url or not url.startswith(("http://", "https://")):
        return ""
    lower = url.lower()
    if any(skip in lower for skip in ("youtube.com/", "youtu.be/", ".pdf", ".mp3", ".mp4", ".zip")):
        return ""
    extracted = ""
    try:
        async with httpx.AsyncClient(timeout=timeout, follow_redirects=True) as client:
            resp = await client.get(url, headers=_HEADERS)
            if resp.status_code < 400:
                ctype = resp.headers.get("content-type", "").lower()
                if "html" in ctype or "text/" in ctype:
                    extracted = extract_text_from_html(resp.text[:500_000], url=str(resp.url))
    except Exception as exc:
        logger.debug("Full-text fetch failed for %s: %s", url, type(exc).__name__)

    if len(extracted) >= 300 or not exa_api_key:
        return extracted

    # Tier 2: Exa /contents fallback when publisher blocks or returns JS shell
    try:
        from .exa_client import exa_get_contents

        contents = await exa_get_contents(exa_api_key, [url])
        exa_text = contents.get(url) or next(iter(contents.values()), "")
        if len(exa_text) > len(extracted):
            return exa_text[:18000]
    except Exception as exc:
        logger.debug("Exa contents fallback failed for %s: %s", url, type(exc).__name__)
    return extracted