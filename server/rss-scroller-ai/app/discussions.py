from __future__ import annotations

import html
import re
import time
from typing import Any

import httpx
from bs4 import BeautifulSoup

HN_ID_RE = re.compile(r"news\.ycombinator\.com/item\?id=(\d+)", re.I)
REDDIT_URL_RE = re.compile(
    r"(https?://(?:(?:www|old|np|m)\.)?reddit\.com/r/[A-Za-z0-9_]+/comments/[A-Za-z0-9]+(?:/[^?#\s\"'<>]*)?)",
    re.I,
)
REDDIT_ID_RE = re.compile(r"/comments/([A-Za-z0-9]+)", re.I)

_CACHE_TTL_SECONDS = 300.0
_CACHE: dict[str, tuple[float, dict[str, Any]]] = {}

_USER_AGENT = "macos:com.rssscroller.app:v1.8 (self-hosted RSS reader)"


def extract_hn_id(url: str = "", comments_url: str = "") -> str | None:
    for candidate in (comments_url, url):
        if not candidate:
            continue
        m = HN_ID_RE.search(candidate)
        if m:
            return m.group(1)
    return None


def extract_reddit_url(url: str = "", comments_url: str = "") -> str | None:
    for candidate in (comments_url, url):
        if not candidate:
            continue
        m = REDDIT_URL_RE.search(candidate)
        if m:
            raw = m.group(1).rstrip("/")
            raw = re.sub(r"^https?://(?:old|np|m)\.reddit\.com", "https://www.reddit.com", raw, flags=re.I)
            raw = re.sub(r"^http://", "https://", raw, flags=re.I)
            return raw
    return None


def _clean_comment_html(raw_html: str) -> str:
    if not raw_html:
        return ""
    unescaped = html.unescape(raw_html)
    soup = BeautifulSoup(unescaped, "lxml")
    for p in soup.find_all("p"):
        p.insert_before("\n\n")
    for br in soup.find_all("br"):
        br.replace_with("\n")
    for a in soup.find_all("a", href=True):
        href = str(a["href"]).strip()
        text = a.get_text(" ", strip=True)
        if href.startswith(("http://", "https://")) and (not text or text.endswith("...")):
            a.replace_with(href)
    text = soup.get_text()
    text = re.sub(r"\r\n?", "\n", text)
    text = re.sub(r"\n{3,}", "\n\n", text)
    return text.strip()


def flatten_hn_tree(
    children: list[dict[str, Any]],
    *,
    op_author: str = "",
    max_comments: int = 120,
    max_depth: int = 5,
) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    op_lower = op_author.strip().lower()

    def walk(nodes: list[dict[str, Any]], depth: int) -> None:
        if depth > max_depth or len(out) >= max_comments:
            return
        for node in nodes:
            if len(out) >= max_comments:
                return
            if not isinstance(node, dict):
                continue
            raw_text = str(node.get("text") or "").strip()
            author = str(node.get("author") or "").strip()
            sub_children = [c for c in (node.get("children") or []) if isinstance(c, dict)]
            cleaned = _clean_comment_html(raw_text)
            if cleaned and author:
                out.append(
                    {
                        "id": str(node.get("id") or ""),
                        "author": author,
                        "is_op": bool(op_lower and author.lower() == op_lower),
                        "text": cleaned,
                        "created_at": str(node.get("created_at") or ""),
                        "depth": depth,
                        "points": int(node["points"]) if isinstance(node.get("points"), int) else None,
                        "child_count": len(sub_children),
                    }
                )
                walk(sub_children, depth + 1)
            elif sub_children:
                walk(sub_children, depth)

    walk(children, 0)
    return out


def _flatten_reddit_tree(
    children: list[dict[str, Any]],
    *,
    op_author: str = "",
    max_comments: int = 100,
    max_depth: int = 4,
) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    op_lower = op_author.strip().lower()

    def walk(nodes: list[dict[str, Any]], depth: int) -> None:
        if depth > max_depth or len(out) >= max_comments:
            return
        for node in nodes:
            if len(out) >= max_comments:
                return
            if not isinstance(node, dict) or node.get("kind") != "t1":
                continue
            data = node.get("data") or {}
            author = str(data.get("author") or "").strip()
            body_html = str(data.get("body_html") or "")
            body = _clean_comment_html(body_html) if body_html else str(data.get("body") or "").strip()
            if not body or body in ("[deleted]", "[removed]") or author in ("", "[deleted]"):
                continue
            replies = data.get("replies")
            sub_children: list[dict[str, Any]] = []
            if isinstance(replies, dict):
                sub_children = [c for c in ((replies.get("data") or {}).get("children") or []) if isinstance(c, dict)]
            created_utc = data.get("created_utc")
            created_iso = (
                time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(float(created_utc)))
                if isinstance(created_utc, (int, float))
                else ""
            )
            out.append(
                {
                    "id": str(data.get("id") or ""),
                    "author": author,
                    "is_op": bool(op_lower and author.lower() == op_lower) or bool(data.get("is_submitter")),
                    "text": body,
                    "created_at": created_iso,
                    "depth": depth,
                    "points": int(data["score"]) if isinstance(data.get("score"), int) else None,
                    "child_count": len(sub_children),
                }
            )
            walk(sub_children, depth + 1)

    walk(children, 0)
    return out


async def fetch_discussion(url: str = "", comments_url: str = "") -> dict[str, Any]:
    hn_id = extract_hn_id(url=url, comments_url=comments_url)
    if hn_id:
        cache_key = f"hn:{hn_id}"
        cached = _CACHE.get(cache_key)
        if cached and time.time() - cached[0] < _CACHE_TTL_SECONDS:
            return cached[1]
        async with httpx.AsyncClient(timeout=10.0, follow_redirects=True, headers={"User-Agent": _USER_AGENT}) as client:
            resp = await client.get(f"https://hn.algolia.com/api/v1/items/{hn_id}")
            resp.raise_for_status()
            data = resp.json()
        author = str(data.get("author") or "")
        raw_children = [c for c in (data.get("children") or []) if isinstance(c, dict)]
        comments = flatten_hn_tree(raw_children, op_author=author)
        article_url = str(data.get("url") or "").strip()
        if "news.ycombinator.com/item" in article_url.lower():
            article_url = ""
        result = {
            "kind": "hackernews",
            "item_id": hn_id,
            "title": str(data.get("title") or ""),
            "author": author,
            "points": int(data.get("points") or 0),
            "num_comments": len(comments),
            "article_url": article_url,
            "comments_url": f"https://news.ycombinator.com/item?id={hn_id}",
            "self_text": _clean_comment_html(str(data.get("text") or "")),
            "comments": comments,
            "fallback_web": False,
        }
        _CACHE[cache_key] = (time.time(), result)
        return result

    reddit_url = extract_reddit_url(url=url, comments_url=comments_url)
    if reddit_url:
        m_id = REDDIT_ID_RE.search(reddit_url)
        item_id = m_id.group(1) if m_id else reddit_url
        cache_key = f"reddit:{item_id}"
        cached = _CACHE.get(cache_key)
        if cached and time.time() - cached[0] < _CACHE_TTL_SECONDS:
            return cached[1]
        try:
            async with httpx.AsyncClient(timeout=8.0, follow_redirects=True, headers={"User-Agent": _USER_AGENT}) as client:
                resp = await client.get(f"{reddit_url}.json?limit=60&depth=4")
                if resp.status_code == 200:
                    payload = resp.json()
                    if isinstance(payload, list) and len(payload) >= 2:
                        post_data = (((payload[0] or {}).get("data") or {}).get("children") or [{}])[0].get("data") or {}
                        comment_nodes = ((payload[1] or {}).get("data") or {}).get("children") or []
                        author = str(post_data.get("author") or "")
                        comments = _flatten_reddit_tree(comment_nodes, op_author=author)
                        ext_url = "" if post_data.get("is_self") else str(post_data.get("url") or "").strip()
                        if "reddit.com" in ext_url.lower():
                            ext_url = ""
                        result = {
                            "kind": "reddit",
                            "item_id": item_id,
                            "title": str(post_data.get("title") or ""),
                            "author": author,
                            "points": int(post_data.get("score") or 0),
                            "num_comments": int(post_data.get("num_comments") or len(comments)),
                            "article_url": ext_url,
                            "comments_url": reddit_url,
                            "self_text": _clean_comment_html(str(post_data.get("selftext_html") or "")),
                            "comments": comments,
                            "fallback_web": False,
                        }
                        _CACHE[cache_key] = (time.time(), result)
                        return result
        except Exception:
            pass
        fallback = {
            "kind": "reddit",
            "item_id": item_id,
            "title": "",
            "author": "",
            "points": 0,
            "num_comments": 0,
            "article_url": "",
            "comments_url": reddit_url,
            "self_text": "",
            "comments": [],
            "fallback_web": True,
        }
        return fallback

    return {
        "kind": "hackernews",
        "item_id": "",
        "title": "",
        "author": "",
        "points": 0,
        "num_comments": 0,
        "article_url": "",
        "comments_url": comments_url or url,
        "self_text": "",
        "comments": [],
        "fallback_web": True,
    }
