from __future__ import annotations

import datetime as dt
import email.utils
import html
import json
import logging
import re
import time
from typing import Any
from urllib.parse import urlencode

import httpx
import numpy as np

from .config import Settings
from .llm import LLMClient
from .storage import IntelligenceStore

logger = logging.getLogger("rss-scroller-ai.x")
X_API_BASE = "https://api.x.com/2"

DEFAULT_AI_HANDLES = [
    "karpathy",
    "sama",
    "AnthropicAI",
    "OpenAI",
    "GoogleDeepMind",
    "simonw",
    "swyx",
    "gdb",
    "fchollet",
    "ylecun",
    "emollick",
    "drjimfan",
    "lmsysorg",
    "huggingface",
    "DeepSeek_AI",
    "Alibaba_Qwen",
    "JeffDean",
    "OfficialLoganK",
    "claudeai",
    "cursor_ai",
]


def _xml_escape(s: str) -> str:
    return (
        str(s or "")
        .replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
        .replace("'", "&apos;")
    )


def _cdata_safe(s: str) -> str:
    return str(s or "").replace("]]>", "]]]]><![CDATA[>")


def chunk_handle_queries(handles: list[str], max_len: int = 460) -> list[str]:
    """Pack (from:a OR from:b ...) -is:retweet -is:reply lang:en under X's 512-char query cap."""
    clean = [h.strip().lstrip("@") for h in handles if h and re.fullmatch(r"@?[A-Za-z0-9_]{1,15}", h.strip())]
    if not clean:
        return []
    suffix = ") -is:retweet -is:reply lang:en"
    prefix = "("
    budget = max(80, max_len - len(prefix) - len(suffix))
    chunks: list[str] = []
    cur: list[str] = []
    cur_len = 0
    for h in clean:
        tok = f"from:{h}"
        add_len = len(tok) if not cur else len(tok) + 4  # " OR "
        if cur and cur_len + add_len > budget:
            chunks.append(prefix + " OR ".join(cur) + suffix)
            cur = [tok]
            cur_len = len(tok)
        else:
            cur.append(tok)
            cur_len += add_len
    if cur:
        chunks.append(prefix + " OR ".join(cur) + suffix)
    return chunks


def expand_tweet_urls(tweet: dict[str, Any]) -> tuple[str, list[str]]:
    """Expand t.co URLs inside tweet text using entities.urls and return external links."""
    text = str(tweet.get("text") or "").strip()
    entities = tweet.get("entities") or {}
    ext_links: list[str] = []
    for u in entities.get("urls") or []:
        short = str(u.get("url") or "")
        expanded = str(u.get("expanded_url") or u.get("unwound_url") or "").strip()
        if not short or not expanded:
            continue
        is_media = "pic.twitter.com" in expanded or "twitter.com/" in expanded or "x.com/" in expanded
        if is_media and "/status/" not in expanded:
            text = text.replace(short, "").strip()
        else:
            text = text.replace(short, expanded)
            if expanded.startswith(("http://", "https://")) and not is_media and expanded not in ext_links:
                ext_links.append(expanded)
    text = re.sub(r"[ \t]{2,}", " ", text).strip()
    return text, ext_links


def get_x_config(settings: Settings, store: IntelligenceStore) -> dict[str, Any]:
    raw = store.get_meta("x_config_json", "")
    saved: dict[str, Any] = {}
    if raw:
        try:
            loaded = json.loads(raw)
            if isinstance(loaded, dict):
                saved = loaded
        except Exception:
            pass
    env_handles = [h.strip().lstrip("@") for h in settings.x_handles.split(",") if h.strip()]
    handles = saved.get("handles")
    if not isinstance(handles, list) or not handles:
        handles = env_handles or list(DEFAULT_AI_HANDLES)
    return {
        "list_id": str(saved.get("list_id") or settings.x_list_id or "").strip(),
        "follow_username": str(saved.get("follow_username") or settings.x_follow_username or "").strip().lstrip("@"),
        "handles": [str(h).strip().lstrip("@") for h in handles if str(h).strip()],
        "refresh_minutes": int(saved.get("refresh_minutes") or settings.x_refresh_minutes or 60),
    }


def save_x_config(store: IntelligenceStore, data: dict[str, Any]) -> dict[str, Any]:
    clean: dict[str, Any] = {}
    if "list_id" in data:
        clean["list_id"] = str(data.get("list_id") or "").strip()
    if "follow_username" in data:
        clean["follow_username"] = str(data.get("follow_username") or "").strip().lstrip("@")
    if "handles" in data and isinstance(data["handles"], list):
        clean["handles"] = [
            str(h).strip().lstrip("@")
            for h in data["handles"]
            if re.fullmatch(r"@?[A-Za-z0-9_]{1,15}", str(h).strip())
        ]
    if "refresh_minutes" in data:
        clean["refresh_minutes"] = max(15, min(720, int(data["refresh_minutes"])))
    store.set_meta("x_config_json", json.dumps(clean))
    return clean


def _normalize_tweets(payload: dict[str, Any]) -> list[dict[str, Any]]:
    data = payload.get("data") or []
    includes = payload.get("includes") or {}
    users = {str(u["id"]): u for u in (includes.get("users") or []) if isinstance(u, dict) and u.get("id")}
    out: list[dict[str, Any]] = []
    for t in data:
        if not isinstance(t, dict) or not t.get("id"):
            continue
        author = users.get(str(t.get("author_id") or ""), {})
        username = str(author.get("username") or "unknown")
        name = str(author.get("name") or username)
        clean_text, ext_links = expand_tweet_urls(t)
        metrics = t.get("public_metrics") or {}
        likes = int(metrics.get("like_count") or 0)
        rts = int(metrics.get("retweet_count") or 0)
        quotes = int(metrics.get("quote_count") or 0)
        bookmarks = int(metrics.get("bookmark_count") or 0)
        if len(clean_text) < 45 and not ext_links and likes < 150:
            continue
        score = likes + (3 * rts) + (2 * quotes) + (2 * bookmarks)
        out.append(
            {
                "id": str(t["id"]),
                "username": username,
                "name": name,
                "text": clean_text,
                "links": ext_links,
                "url": f"https://x.com/{username}/status/{t['id']}",
                "created_at": str(t.get("created_at") or ""),
                "likes": likes,
                "retweets": rts,
                "quotes": quotes,
                "bookmarks": bookmarks,
                "score": score,
            }
        )
    return out


async def _resolve_following_handles(client: httpx.AsyncClient, headers: dict[str, str], username: str) -> list[str]:
    try:
        u = await client.get(f"{X_API_BASE}/users/by/username/{username}", headers=headers)
        if u.status_code >= 400:
            return []
        uid = str((u.json().get("data") or {}).get("id") or "")
        if not uid:
            return []
        f = await client.get(f"{X_API_BASE}/users/{uid}/following", params={"max_results": "100", "user.fields": "username"}, headers=headers)
        if f.status_code >= 400:
            return []
        return [str(x["username"]) for x in (f.json().get("data") or []) if x.get("username")]
    except Exception as exc:
        logger.warning("X following lookup failed: %s", type(exc).__name__)
        return []


async def fetch_recent_x_posts(settings: Settings, store: IntelligenceStore) -> list[dict[str, Any]]:
    if not settings.x_bearer_token:
        return []
    cfg = get_x_config(settings, store)
    headers = {
        "Authorization": f"Bearer {settings.x_bearer_token}",
        "User-Agent": "RSSScrollerAI/1.4",
    }
    posts: dict[str, dict[str, Any]] = {}
    fields = {
        "tweet.fields": "created_at,public_metrics,author_id,entities",
        "expansions": "author_id",
        "user.fields": "username,name",
    }

    async with httpx.AsyncClient(timeout=15.0) as client:
        if cfg["list_id"]:
            params = {**fields, "max_results": "50"}
            resp = await client.get(f"{X_API_BASE}/lists/{cfg['list_id']}/tweets?{urlencode(params)}", headers=headers)
            if resp.status_code < 400:
                for p in _normalize_tweets(resp.json()):
                    posts[p["id"]] = p
            else:
                logger.warning("X list fetch HTTP %s", resp.status_code)
        else:
            handles = list(cfg["handles"])
            if cfg["follow_username"]:
                resolved = await _resolve_following_handles(client, headers, cfg["follow_username"])
                if resolved:
                    handles = resolved
            for query in chunk_handle_queries(handles):
                params = {**fields, "query": query, "max_results": "25"}
                resp = await client.get(f"{X_API_BASE}/tweets/search/recent?{urlencode(params)}", headers=headers)
                if resp.status_code >= 400:
                    logger.warning("X search HTTP %s", resp.status_code)
                    continue
                for p in _normalize_tweets(resp.json()):
                    posts[p["id"]] = p

    ranked = sorted(posts.values(), key=lambda x: (x["score"], x["created_at"]), reverse=True)
    return ranked[:40]


def _make_headline(text: str, max_len: int = 92) -> str:
    first = re.split(r"(?<=[.!?])\s+|\n+", text.strip(), maxsplit=1)[0]
    first = re.sub(r"https?://\S+", "", first).strip()
    if not first:
        first = text.strip()
    if len(first) <= max_len:
        return first
    return first[:max_len].rsplit(" ", 1)[0] + "…"


def _metrics_line(p: dict[str, Any]) -> str:
    return f"{p['likes']} likes · {p['retweets']} reposts · {p['bookmarks']} bookmarks"


def _rfc2822(iso_str: str) -> str:
    try:
        parsed = dt.datetime.fromisoformat(iso_str.replace("Z", "+00:00"))
        return email.utils.format_datetime(parsed)
    except Exception:
        return email.utils.format_datetime(dt.datetime.now(dt.timezone.utc))


def load_cached_x_items(store: IntelligenceStore) -> tuple[list[dict[str, Any]], float]:
    raw = store.get_meta("x_feed_cache_json", "")
    if not raw:
        return [], 0.0
    try:
        data = json.loads(raw)
        items = data.get("items") or []
        ts = float(data.get("refreshed_epoch") or 0.0)
        return (items if isinstance(items, list) else []), ts
    except Exception:
        return [], 0.0


async def build_trending_x_items(
    settings: Settings,
    store: IntelligenceStore,
    llm: LLMClient,
    *,
    force: bool = False,
) -> dict[str, Any]:
    if not settings.x_bearer_token:
        return {"count": 0, "clusters": 0, "skipped": "no_token"}
    cfg = get_x_config(settings, store)
    cached_items, cached_epoch = load_cached_x_items(store)
    age_sec = time.time() - cached_epoch
    if not force and cached_items and age_sec < (cfg["refresh_minutes"] * 60):
        return {"count": len(cached_items), "cached": True}

    posts = await fetch_recent_x_posts(settings, store)
    if not posts:
        return {"count": len(cached_items), "clusters": 0, "fetched": 0}

    # Embed and cluster posts across distinct authors (cosine >= 0.64)
    vecs = await llm.embed_texts([f"@{p['username']}: {p['text'][:800]}" for p in posts])
    parent = list(range(len(posts)))

    def find(i: int) -> int:
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for i in range(len(posts)):
        for j in range(i + 1, len(posts)):
            if posts[i]["username"] == posts[j]["username"]:
                continue
            if len(vecs[i]) != len(vecs[j]):
                continue
            if float(np.dot(vecs[i], vecs[j])) >= 0.64:
                ri, rj = find(i), find(j)
                if ri != rj:
                    parent[rj] = ri

    groups: dict[int, list[dict[str, Any]]] = {}
    for idx, p in enumerate(posts):
        groups.setdefault(find(idx), []).append(p)

    # Multi-author trending clusters first, then highest-engagement single posts
    ordered_groups = sorted(
        groups.values(),
        key=lambda g: (len({x["username"] for x in g}) >= 2, sum(x["score"] for x in g)),
        reverse=True,
    )

    items: list[dict[str, Any]] = []
    cluster_count = 0
    for grp in ordered_groups[:35]:
        grp.sort(key=lambda x: x["score"], reverse=True)
        lead = grp[0]
        distinct_authors = list(dict.fromkeys(f"@{x['username']}" for x in grp))
        newest_iso = max(x["created_at"] for x in grp)
        total_score = sum(x["score"] for x in grp)

        if len(distinct_authors) >= 2:
            cluster_count += 1
            joined = "\n\n".join(f"@{x['username']} ({x['likes']} likes): {x['text'][:400]}" for x in grp[:6])
            title = f"{len(distinct_authors)} voices: {_make_headline(lead['text'], 72)}"
            blurb = lead["text"][:260]
            try:
                raw_json = await llm.chat_json(
                    "Synthesize a trending AI topic from multiple X posts. Crisp, factual, zero hype.",
                    f"Posts:\n{joined}\n\n"
                    'Return JSON: {"headline": "<max 10 words>", "summary": "<2 crisp sentences explaining what happened and why it matters>"}',
                    max_tokens=180,
                    temperature=0.2,
                    tier="fast",
                )
                if raw_json.get("headline"):
                    title = f"{len(distinct_authors)} voices: {str(raw_json['headline']).strip()[:90]}"
                if raw_json.get("summary"):
                    blurb = str(raw_json["summary"]).strip()[:320]
            except Exception:
                pass

            parts = [f"<p><strong>{html.escape(blurb)}</strong></p>", "<ul>"]
            for x in grp[:6]:
                links_html = " ".join(
                    f'<a href="{html.escape(u, quote=True)}">{html.escape(u[:60])}</a>'
                    for u in x["links"][:2]
                )
                extra = f"<br/>{links_html}" if links_html else ""
                parts.append(
                    f'<li><a href="{html.escape(x["url"], quote=True)}"><strong>@{html.escape(x["username"])}</strong></a>: '
                    f'{html.escape(x["text"])} <em>({_metrics_line(x)})</em>{extra}</li>'
                )
            parts.append("</ul>")
            items.append(
                {
                    "id": f"x-cluster-{lead['id']}-{len(grp)}",
                    "title": title,
                    "link": lead["url"],
                    "author": ", ".join(distinct_authors[:4]),
                    "pub_date": newest_iso,
                    "description": blurb,
                    "content_html": "\n".join(parts),
                    "category": "Trending Cluster",
                    "score": total_score,
                }
            )
        else:
            links_html = "".join(
                f'<li><a href="{html.escape(u, quote=True)}">{html.escape(u)}</a></li>'
                for u in lead["links"][:4]
            )
            links_block = f"<ul>{links_html}</ul>" if links_html else ""
            body_html = (
                f"<p>{html.escape(lead['text']).replace(chr(10), '<br/>')}</p>"
                f"{links_block}"
                f'<p><em>{_metrics_line(lead)} · <a href="{html.escape(lead["url"], quote=True)}">View on X</a></em></p>'
            )
            items.append(
                {
                    "id": f"x-post-{lead['id']}",
                    "title": f"@{lead['username']}: {_make_headline(lead['text'])}",
                    "link": lead["url"],
                    "author": f"@{lead['username']}",
                    "pub_date": lead["created_at"],
                    "description": lead["text"][:280],
                    "content_html": body_html,
                    "category": "X Highlight",
                    "score": lead["score"],
                }
            )

    refreshed_at = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    store.set_meta(
        "x_feed_cache_json",
        json.dumps({"refreshed_epoch": time.time(), "refreshed_at": refreshed_at, "items": items}),
    )
    return {"count": len(items), "clusters": cluster_count, "fetched": len(posts), "refreshed_at": refreshed_at}


def render_x_rss(items: list[dict[str, Any]], *, self_url: str = "") -> str:
    now_rfc = email.utils.format_datetime(dt.datetime.now(dt.timezone.utc))
    self_link = (
        f'\n    <atom:link href="{_xml_escape(self_url)}" rel="self" type="application/rss+xml" />'
        if self_url
        else ""
    )
    entries = []
    for it in items[:40]:
        pub = _rfc2822(str(it.get("pub_date") or ""))
        cat = _xml_escape(str(it.get("category") or "AI"))
        entries.append(
            f"  <item>\n"
            f"    <title>{_xml_escape(str(it.get('title') or ''))}</title>\n"
            f"    <link>{_xml_escape(str(it.get('link') or ''))}</link>\n"
            f'    <guid isPermaLink="false">{_xml_escape(str(it.get("id") or ""))}</guid>\n'
            f"    <pubDate>{pub}</pubDate>\n"
            f"    <dc:creator>{_xml_escape(str(it.get('author') or 'X'))}</dc:creator>\n"
            f"    <category>{cat}</category>\n"
            f"    <description>{_xml_escape(str(it.get('description') or ''))}</description>\n"
            f"    <content:encoded><![CDATA[{_cdata_safe(str(it.get('content_html') or ''))}]]></content:encoded>\n"
            f"  </item>"
        )
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/" '
        'xmlns:atom="http://www.w3.org/2005/Atom" '
        'xmlns:content="http://purl.org/rss/1.0/modules/content/">\n'
        "  <channel>\n"
        f"    <title>Trending AI on X</title>{self_link}\n"
        "    <link>https://x.com</link>\n"
        "    <description>Clustered, high-signal AI posts from your X circle (retweets &amp; replies filtered).</description>\n"
        "    <language>en</language>\n"
        f"    <lastBuildDate>{now_rfc}</lastBuildDate>\n"
        + "\n".join(entries)
        + "\n  </channel>\n</rss>"
    )