from __future__ import annotations

import datetime as dt
import email.utils
import html
import json
import logging
import math
import re
import time
from typing import Any
from urllib.parse import urlencode

import httpx
import numpy as np

from .config import Settings
from .llm import LLMClient
from .storage import IntelligenceStore
from .triage import compute_taste_profile

logger = logging.getLogger("rss-scroller-ai.x")
X_API_BASE = "https://api.x.com/2"

DEFAULT_SEED_HANDLES = [
    # AI & agents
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
    # Apple / indie tech / products
    "gruber",
    "markgurman",
    "MKBHD",
    "levelsio",
    "paulg",
    "garrytan",
    "dhh",
    "stroughtonsmith",
    "benthompson",
    "caseynewton",
    # Photography & smart home
    "PetaPixel",
    "DPReview",
    "LeicaRumors",
    "home_assistant",
]

DEFAULT_AI_HANDLES = DEFAULT_SEED_HANDLES  # backward-compatible alias

DEFAULT_BREAKOUT_TOPICS = [
    {
        "label": "AI & Coding Agents",
        "query": '("claude" OR "openai" OR "gemini" OR "deepseek" OR "qwen" OR "coding agent" OR "open-source model") -is:retweet -is:reply lang:en',
    },
    {
        "label": "Cameras & Photo",
        "query": '("leica" OR "fujifilm" OR "sony alpha" OR "mirrorless" OR "35mm film" OR "medium format") -is:retweet -is:reply lang:en',
    },
    {
        "label": "Apple & iOS",
        "query": '("iOS" OR "macOS" OR "SwiftUI" OR "Apple Silicon" OR "iPhone" OR "iPad") -is:retweet -is:reply lang:en',
    },
    {
        "label": "Smart Home & EVs",
        "query": '("HomeKit" OR "Home Assistant" OR "Matter smart home" OR "Mercedes" OR "MB.DRIVE" OR "self-driving") -is:retweet -is:reply lang:en',
    },
]

SLOP_RE = re.compile(
    r"you may need to save this|bookmark this|save this post|a thread\s*🧵|"
    r"\bcomment\s+['\"a-z0-9_]+\s+(?:and|for|to get)\b|\breply\s+['\"a-z0-9_]+\s+for\b|"
    r"@grok\b|drop a\s+.{0,18}\s+below|\bairdrop\b|\bpresale\b|\bgiveaway\b|"
    r"\bfollow\b.{0,24}\bretweet\b",
    re.I,
)


def is_slop_post(text: str) -> bool:
    return bool(SLOP_RE.search(text or ""))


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
    clean = list(
        dict.fromkeys(
            h.strip().lstrip("@")
            for h in handles
            if h and re.fullmatch(r"@?[A-Za-z0-9_]{1,15}", h.strip())
        )
    )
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
        add_len = len(tok) if not cur else len(tok) + 4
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


SELF_MEDIA_URL_RE = re.compile(
    r"https?://(?:(?:www|mobile)\.)?(?:(?:x|twitter)\.com/[^/\s<>'\"]+/status/\d+/(?:photo|video)/\d+|pic\.(?:twitter|x)\.com/\S+)(?:\?[^\s<>'\"]*)?",
    re.I,
)
X_STATUS_URL_RE = re.compile(
    r"https?://(?:(?:www|mobile)\.)?(?:x|twitter)\.com/([A-Za-z0-9_]+)/status/(\d+)(?:\?[^\s<>'\"]*)?",
    re.I,
)
BARE_URL_RE = re.compile(r"https?://[^\s<>'\")]+", re.I)


def _clean_display_url(url: str, max_len: int = 42) -> str:
    clean = re.sub(r"^https?://", "", str(url or "").strip(), flags=re.I)
    clean = re.sub(r"^www\.", "", clean, flags=re.I).rstrip("/")
    if max_len > 8 and len(clean) > max_len:
        return clean[: max_len - 1] + "…"
    return clean


def _plural(n: int, singular: str, plural: str) -> str:
    return f"{_fmt_num(n)} {singular if n == 1 else plural}"


def _fix_metric_grammar(text: str) -> str:
    out = re.sub(r"\b1\s+likes\b", "1 like", str(text or ""), flags=re.I)
    out = re.sub(r"\b1\s+reposts\b", "1 repost", out, flags=re.I)
    out = re.sub(r"\b1\s+bookmarks\b", "1 bookmark", out, flags=re.I)
    return out


def _normalize_quoted_status_url(url: str) -> dict[str, str] | None:
    if SELF_MEDIA_URL_RE.search(url or ""):
        return None
    m = X_STATUS_URL_RE.fullmatch((url or "").strip())
    if not m:
        return None
    handle, status_id = m.group(1), m.group(2)
    label = "Quoted post" if handle.lower() in {"i", "web", "intent"} else f"Quoted @{handle}"
    return {
        "handle": "" if handle.lower() in {"i", "web", "intent"} else f"@{handle}",
        "label": label,
        "status_id": status_id,
        "url": f"https://x.com/{handle}/status/{status_id}",
    }


def _split_trailing_punct(raw: str) -> tuple[str, str]:
    url = raw
    trailing = ""
    while url and url[-1] in ".,!?;:":
        trailing = url[-1] + trailing
        url = url[:-1]
    return url, trailing


def _linkify_escaped_text(text: str) -> str:
    out: list[str] = []
    cursor = 0
    for m in BARE_URL_RE.finditer(text):
        if m.start() > cursor:
            out.append(html.escape(text[cursor : m.start()]))
        raw_url, trailing = _split_trailing_punct(m.group(0))
        if raw_url.startswith(("http://", "https://")):
            out.append(
                f'<a href="{html.escape(raw_url, quote=True)}">{html.escape(_clean_display_url(raw_url))}</a>'
            )
            if trailing:
                out.append(html.escape(trailing))
        else:
            out.append(html.escape(m.group(0)))
        cursor = m.end()
    if cursor < len(text):
        out.append(html.escape(text[cursor:]))
    return "".join(out)


def _render_tweet_body_html(
    text: str,
    *,
    quoted_links: list[dict[str, str]] | None = None,
    ext_links: list[str] | None = None,
) -> str:
    cleaned = SELF_MEDIA_URL_RE.sub("", str(text or "")).replace("\r\n", "\n").replace("\r", "\n")
    cleaned = re.sub(r"[ \t]{2,}", " ", cleaned).strip()
    paragraphs = [p.strip() for p in re.split(r"\n{2,}", cleaned) if p.strip()]
    parts: list[str] = []
    inline_url_keys: set[str] = set()
    for p in paragraphs:
        for m in BARE_URL_RE.finditer(p):
            raw_url, _ = _split_trailing_punct(m.group(0))
            inline_url_keys.add(_clean_display_url(raw_url, max_len=1000).lower())
        lines = [_linkify_escaped_text(line.strip()) for line in p.split("\n") if line.strip()]
        if lines:
            parts.append(f"<p>{'<br/>'.join(lines)}</p>")

    for q in quoted_links or []:
        q_url = str(q.get("url") or "").strip()
        q_label = str(q.get("label") or "Quoted post").strip()
        if q_url:
            parts.append(
                f'<blockquote><a href="{html.escape(q_url, quote=True)}">{html.escape(q_label)}</a></blockquote>'
            )

    extra = [
        u
        for u in (ext_links or [])
        if u and _clean_display_url(u, max_len=1000).lower() not in inline_url_keys
    ]
    if extra:
        lis = "".join(
            f'<li><a href="{html.escape(u, quote=True)}">{html.escape(_clean_display_url(u))}</a></li>'
            for u in extra[:4]
        )
        parts.append(f"<ul>{lis}</ul>")
    return "\n".join(parts)


def extract_tweet_parts(tweet: dict[str, Any]) -> tuple[str, list[str], list[dict[str, str]]]:
    """Expand t.co URLs inside tweet text (preferring full note_tweet), stripping self-media links and separating quoted/external links."""
    note_tweet = tweet.get("note_tweet") or {}
    text = str(note_tweet.get("text") or tweet.get("text") or "").strip()
    text = html.unescape(text)
    tweet_id = str(tweet.get("id") or "")
    note_urls = (note_tweet.get("entities") or {}).get("urls") or []
    base_urls = (tweet.get("entities") or {}).get("urls") or []
    ext_links: list[str] = []
    quoted_links: list[dict[str, str]] = []
    seen_quoted: set[str] = set()
    seen_ext: set[str] = set()

    for u in [*note_urls, *base_urls]:
        short = str(u.get("url") or "")
        expanded = str(u.get("expanded_url") or u.get("unwound_url") or "").strip()
        if not short or not expanded:
            continue
        has_media_key = bool(u.get("media_key"))
        is_self_media = has_media_key or bool(SELF_MEDIA_URL_RE.search(expanded))
        if is_self_media:
            text = text.replace(short, "").strip()
            continue

        quoted = _normalize_quoted_status_url(expanded)
        if quoted is not None:
            text = text.replace(short, "").strip()
            if quoted["status_id"] != tweet_id and quoted["url"].lower() not in seen_quoted:
                seen_quoted.add(quoted["url"].lower())
                quoted_links.append(quoted)
            continue

        is_x_internal = bool(re.match(r"https?://(?:(?:www|mobile)\.)?(?:x|twitter)\.com/", expanded, re.I))
        if is_x_internal:
            text = text.replace(short, "").strip()
            continue

        text = text.replace(short, expanded)
        ext_key = _clean_display_url(expanded, max_len=1000).lower()
        if expanded.startswith(("http://", "https://")) and ext_key not in seen_ext:
            seen_ext.add(ext_key)
            ext_links.append(expanded)

    # Also clean any un-shortened self-media or status URLs already in raw text
    text = SELF_MEDIA_URL_RE.sub("", text)
    for m in list(X_STATUS_URL_RE.finditer(text)):
        quoted = _normalize_quoted_status_url(m.group(0))
        if quoted is not None:
            text = text.replace(m.group(0), "")
            if quoted["status_id"] != tweet_id and quoted["url"].lower() not in seen_quoted:
                seen_quoted.add(quoted["url"].lower())
                quoted_links.append(quoted)

    text = re.sub(r"[ \t]{2,}", " ", text)
    text = re.sub(r" *\n *", "\n", text).strip()
    return text, ext_links, quoted_links


def expand_tweet_urls(tweet: dict[str, Any]) -> tuple[str, list[str]]:
    """Expand t.co URLs inside tweet text using entities.urls and return external links."""
    text, ext_links, _ = extract_tweet_parts(tweet)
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
        handles = env_handles or list(DEFAULT_SEED_HANDLES)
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


def _load_learned_handles(store: IntelligenceStore) -> list[str]:
    raw = store.get_meta("x_learned_handles_json", "")
    if not raw:
        return []
    try:
        arr = json.loads(raw)
        return [str(h).strip().lstrip("@") for h in arr if isinstance(h, str)] if isinstance(arr, list) else []
    except Exception:
        return []


def get_x_learned_state(settings: Settings, store: IntelligenceStore) -> dict[str, Any]:
    _, affinity = compute_taste_profile(store)
    promoted = sorted((h for h, s in affinity.items() if s >= 2.0), key=lambda h: affinity[h], reverse=True)
    muted = sorted((h for h, s in affinity.items() if s <= -3.0), key=lambda h: affinity[h])
    return {
        "promoted_handles": list(dict.fromkeys(promoted + _load_learned_handles(store)))[:30],
        "muted_handles": muted,
        "handle_affinity": {k: round(v, 2) for k, v in sorted(affinity.items(), key=lambda kv: kv[1], reverse=True)[:30]},
        "breakout_topics": [t["label"] for t in DEFAULT_BREAKOUT_TOPICS],
        "seed_handles_count": len(get_x_config(settings, store)["handles"]),
    }


def passes_breakout_gate(post: dict[str, Any]) -> bool:
    if is_slop_post(str(post.get("text") or "")):
        return False
    if int(post.get("followers") or 0) < 5000:
        return False
    return (
        int(post.get("likes") or 0) >= 250
        or int(post.get("bookmarks") or 0) >= 100
        or int(post.get("retweets") or 0) >= 60
    )


def _normalize_tweets(payload: dict[str, Any], *, pool: str = "circle", topic_label: str = "") -> list[dict[str, Any]]:
    data = payload.get("data") or []
    includes = payload.get("includes") or {}
    users = {str(u["id"]): u for u in (includes.get("users") or []) if isinstance(u, dict) and u.get("id")}
    media_by_key: dict[str, str] = {}
    for m in includes.get("media") or []:
        if isinstance(m, dict) and m.get("media_key"):
            m_url = str(m.get("url") or m.get("preview_image_url") or "").strip()
            if m_url.startswith(("http://", "https://")):
                media_by_key[str(m["media_key"])] = m_url
    out: list[dict[str, Any]] = []
    for t in data:
        if not isinstance(t, dict) or not t.get("id"):
            continue
        author = users.get(str(t.get("author_id") or ""), {})
        username = str(author.get("username") or "unknown")
        name = str(author.get("name") or username)
        umetrics = author.get("public_metrics") or {}
        followers = int(umetrics.get("followers_count") or 0)
        clean_text, ext_links, quoted_links = extract_tweet_parts(t)
        if is_slop_post(clean_text):
            continue
        metrics = t.get("public_metrics") or {}
        likes = int(metrics.get("like_count") or 0)
        rts = int(metrics.get("retweet_count") or 0)
        quotes = int(metrics.get("quote_count") or 0)
        bookmarks = int(metrics.get("bookmark_count") or 0)
        if len(clean_text) < 45 and not ext_links and not quoted_links and likes < 150:
            continue
        score = likes + (3 * rts) + (2 * quotes) + (2 * bookmarks)
        media_keys = (t.get("attachments") or {}).get("media_keys") or []
        image_url = next((media_by_key[str(mk)] for mk in media_keys if str(mk) in media_by_key), "")
        item = {
            "id": str(t["id"]),
            "username": username,
            "name": name,
            "followers": followers,
            "text": clean_text,
            "links": ext_links,
            "quoted_links": quoted_links,
            "image_url": image_url,
            "url": f"https://x.com/{username}/status/{t['id']}",
            "created_at": str(t.get("created_at") or ""),
            "likes": likes,
            "retweets": rts,
            "quotes": quotes,
            "bookmarks": bookmarks,
            "score": score,
            "pool": pool,
            "topic_label": topic_label,
        }
        if pool == "breakout" and not passes_breakout_gate(item):
            continue
        out.append(item)
    return out


async def _resolve_following_handles(client: httpx.AsyncClient, headers: dict[str, str], username: str) -> list[str]:
    try:
        u = await client.get(f"{X_API_BASE}/users/by/username/{username}", headers=headers)
        if u.status_code >= 400:
            return []
        uid = str((u.json().get("data") or {}).get("id") or "")
        if not uid:
            return []
        f = await client.get(
            f"{X_API_BASE}/users/{uid}/following",
            params={"max_results": "100", "user.fields": "username"},
            headers=headers,
        )
        if f.status_code >= 400:
            return []
        return [str(x["username"]) for x in (f.json().get("data") or []) if x.get("username")]
    except Exception as exc:
        logger.warning("X following lookup failed: %s", type(exc).__name__)
        return []


async def fetch_recent_x_posts(
    settings: Settings,
    store: IntelligenceStore,
    *,
    promoted_handles: list[str] | None = None,
    muted_handles: set[str] | None = None,
) -> list[dict[str, Any]]:
    if not settings.x_bearer_token:
        return []
    cfg = get_x_config(settings, store)
    muted = {m.lower() for m in (muted_handles or set())}
    headers = {
        "Authorization": f"Bearer {settings.x_bearer_token}",
        "User-Agent": "RSSScrollerAI/1.5",
    }
    posts: dict[str, dict[str, Any]] = {}
    fields = {
        "tweet.fields": "created_at,public_metrics,author_id,entities,attachments,note_tweet",
        "expansions": "author_id,attachments.media_keys",
        "user.fields": "username,name,public_metrics",
        "media.fields": "url,preview_image_url,type",
    }

    async with httpx.AsyncClient(timeout=15.0) as client:
        # Pool 1: Curated multi-topic circle + learned handles (or explicit List/Following)
        if cfg["list_id"]:
            params = {**fields, "max_results": "50"}
            resp = await client.get(f"{X_API_BASE}/lists/{cfg['list_id']}/tweets?{urlencode(params)}", headers=headers)
            if resp.status_code < 400:
                for p in _normalize_tweets(resp.json(), pool="circle"):
                    if p["username"].lower() not in muted:
                        posts[p["id"]] = p
            else:
                logger.warning("X list fetch HTTP %s", resp.status_code)
        else:
            handles = list(cfg["handles"])
            if cfg["follow_username"]:
                resolved = await _resolve_following_handles(client, headers, cfg["follow_username"])
                if resolved:
                    handles = resolved
            for ph in promoted_handles or []:
                if ph.lower() not in {h.lower() for h in handles}:
                    handles.append(ph)
            handles = [h for h in handles if h.lower() not in muted]
            for query in chunk_handle_queries(handles):
                params = {**fields, "query": query, "max_results": "25"}
                resp = await client.get(f"{X_API_BASE}/tweets/search/recent?{urlencode(params)}", headers=headers)
                if resp.status_code >= 400:
                    logger.warning("X circle search HTTP %s", resp.status_code)
                    continue
                for p in _normalize_tweets(resp.json(), pool="circle"):
                    if p["username"].lower() not in muted:
                        posts[p["id"]] = p

        # Pool 2: Strict anti-slop breakout radar across Rohan's topics
        for topic in DEFAULT_BREAKOUT_TOPICS:
            params = {**fields, "query": topic["query"], "sort_order": "relevancy", "max_results": "25"}
            resp = await client.get(f"{X_API_BASE}/tweets/search/recent?{urlencode(params)}", headers=headers)
            if resp.status_code >= 400:
                logger.warning("X breakout (%s) HTTP %s", topic["label"], resp.status_code)
                continue
            for p in _normalize_tweets(resp.json(), pool="breakout", topic_label=topic["label"]):
                if p["username"].lower() in muted:
                    continue
                if p["id"] not in posts:
                    posts[p["id"]] = p

    return list(posts.values())


def _age_hours(iso_str: str) -> float:
    try:
        ts = dt.datetime.fromisoformat(iso_str.replace("Z", "+00:00")).timestamp()
        return max(0.0, (time.time() - ts) / 3600.0)
    except Exception:
        return 12.0


def _make_headline(text: str, max_len: int = 92) -> str:
    cleaned = SELF_MEDIA_URL_RE.sub("", str(text or ""))
    cleaned = X_STATUS_URL_RE.sub("", cleaned).strip()
    first = re.split(r"(?<=[.!?])\s+|\n+", cleaned, maxsplit=1)[0]
    first = BARE_URL_RE.sub(lambda m: _clean_display_url(_split_trailing_punct(m.group(0))[0], max_len=36) + _split_trailing_punct(m.group(0))[1], first)
    first = re.sub(r"[ \t]{2,}", " ", first).strip()
    if not first:
        first = cleaned
    if len(first) <= max_len:
        return first
    return first[:max_len].rsplit(" ", 1)[0] + "…"


def _fmt_num(n: int) -> str:
    if n >= 1000:
        return f"{n / 1000:.1f}k"
    return str(n)


def _metrics_line(p: dict[str, Any]) -> str:
    return (
        f"{_plural(int(p['likes']), 'like', 'likes')} · "
        f"{_plural(int(p['retweets']), 'repost', 'reposts')} · "
        f"{_plural(int(p['bookmarks']), 'bookmark', 'bookmarks')}"
    )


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

    # Compute taste profile & self-learned handle promotions/mutes
    pref_vec, handle_affinity = compute_taste_profile(store)
    learned_prev = _load_learned_handles(store)
    promoted = list(
        dict.fromkeys(
            [h for h, s in sorted(handle_affinity.items(), key=lambda kv: kv[1], reverse=True) if s >= 2.0]
            + learned_prev
        )
    )[:30]
    store.set_meta("x_learned_handles_json", json.dumps(promoted))
    muted = {h for h, s in handle_affinity.items() if s <= -3.0}

    posts = await fetch_recent_x_posts(settings, store, promoted_handles=promoted, muted_handles=muted)
    if not posts:
        return {"count": len(cached_items), "clusters": 0, "fetched": 0}

    # Embed all posts for semantic clustering + taste alignment scoring
    vecs = await llm.embed_texts([f"@{p['username']}: {p['text'][:800]}" for p in posts])
    for p, vec in zip(posts, vecs):
        age_h = _age_hours(p["created_at"])
        velocity = math.log1p(max(0, p["score"])) / ((age_h + 2.0) ** 0.65)
        taste_sim = float(np.dot(pref_vec, vec)) if (pref_vec is not None and len(pref_vec) == len(vec)) else 0.0
        taste_boost = taste_sim * 2.5
        handle_boost = max(-1.5, min(1.5, handle_affinity.get(p["username"].lower(), 0.0) * 0.25))
        breakout_boost = 0.6 if p["pool"] == "breakout" else 0.0
        p["taste_sim"] = taste_sim
        p["for_you_rank"] = velocity + taste_boost + handle_boost + breakout_boost

    # Keep top 55 ranked posts for clustering
    ranked_pairs = sorted(zip(posts, vecs), key=lambda pv: pv[0]["for_you_rank"], reverse=True)[:55]
    posts = [pv[0] for pv in ranked_pairs]
    vecs = [pv[1] for pv in ranked_pairs]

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

    # Multi-author trending clusters get a natural boost, then ordered by personalized rank
    ordered_groups = sorted(
        groups.values(),
        key=lambda g: (len({x["username"] for x in g}) >= 2, max(x["for_you_rank"] for x in g)),
        reverse=True,
    )

    items: list[dict[str, Any]] = []
    cluster_count = 0
    breakout_count = 0
    for grp in ordered_groups[:35]:
        grp.sort(key=lambda x: x["for_you_rank"], reverse=True)
        lead = grp[0]
        distinct_authors = list(dict.fromkeys(f"@{x['username']}" for x in grp))
        newest_iso = max(x["created_at"] for x in grp)
        has_breakout = any(x["pool"] == "breakout" for x in grp)
        if has_breakout:
            breakout_count += 1

        reason_bits: list[str] = []
        if lead["pool"] == "breakout":
            reason_bits.append(f"Breakout radar ({lead['topic_label'] or 'trending'})")
        else:
            reason_bits.append("Your X circle")
        if lead["taste_sim"] >= 0.20:
            reason_bits.append("Matches topics you save")
        reason_str = " · ".join(reason_bits)

        if len(distinct_authors) >= 2:
            cluster_count += 1
            joined = "\n\n".join(f"@{x['username']} ({_fmt_num(x['likes'])} likes): {x['text'][:400]}" for x in grp[:6])
            title = f"{len(distinct_authors)} voices: {_make_headline(lead['text'], 72)}"
            blurb = lead["text"][:260]
            try:
                raw_json = await llm.chat_json(
                    "Synthesize a trending topic from multiple X posts. Crisp, factual, zero hype.",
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

            parts = [
                f"<p><em>{html.escape(reason_str)}</em></p>",
                f"<p><strong>{html.escape(blurb)}</strong></p>",
                "<ul>",
            ]
            cluster_img = next((str(x.get("image_url") or "") for x in grp if x.get("image_url")), "")
            if cluster_img:
                parts.insert(0, f'<p><img src="{html.escape(cluster_img, quote=True)}" alt="" /></p>')
            for x in grp[:6]:
                x_text = SELF_MEDIA_URL_RE.sub("", str(x["text"])).replace("\r\n", "\n")
                x_text_lines = "<br/>".join(_linkify_escaped_text(line.strip()) for line in x_text.split("\n"))
                x_text_lines = re.sub(r"(<br/>){3,}", "<br/><br/>", x_text_lines).strip()
                inline_keys = {
                    _clean_display_url(_split_trailing_punct(m.group(0))[0], max_len=1000).lower()
                    for m in BARE_URL_RE.finditer(x_text)
                }
                q_links = [
                    f'<a href="{html.escape(q["url"], quote=True)}">{html.escape(q["label"])}</a>'
                    for q in (x.get("quoted_links") or [])
                ]
                ext_extra = [
                    f'<a href="{html.escape(u, quote=True)}">{html.escape(_clean_display_url(u))}</a>'
                    for u in (x.get("links") or [])[:2]
                    if _clean_display_url(u, max_len=1000).lower() not in inline_keys
                ]
                footer_links = q_links + ext_extra
                extra = f"<br/>{' · '.join(footer_links)}" if footer_links else ""
                parts.append(
                    f'<li><a href="{html.escape(x["url"], quote=True)}"><strong>@{html.escape(x["username"])}</strong></a>: '
                    f'{x_text_lines} <em>({_metrics_line(x)})</em>{extra}</li>'
                )
            parts.append("</ul>")
            items.append(
                {
                    "id": f"x-cluster-{lead['id']}-{len(grp)}",
                    "title": title,
                    "link": lead["url"],
                    "author": ", ".join(distinct_authors[:4]),
                    "pub_date": newest_iso,
                    "description": f"{reason_str} — {blurb}",
                    "content_html": "\n".join(parts),
                    "image_url": cluster_img,
                    "category": "Trending Cluster",
                    "score": round(lead["for_you_rank"], 3),
                }
            )
        else:
            single_img = str(lead.get("image_url") or "")
            img_block = f'<p><img src="{html.escape(single_img, quote=True)}" alt="" /></p>\n' if single_img else ""
            body_html = (
                f"{img_block}"
                f"<p><em>{html.escape(reason_str)} · {_metrics_line(lead)}</em></p>\n"
                + _render_tweet_body_html(
                    lead["text"],
                    quoted_links=lead.get("quoted_links") or [],
                    ext_links=lead.get("links") or [],
                )
            )
            prefix = "🔥 " if lead["pool"] == "breakout" else ""
            items.append(
                {
                    "id": f"x-post-{lead['id']}",
                    "title": f"{prefix}@{lead['username']}: {_make_headline(lead['text'])}",
                    "link": lead["url"],
                    "author": f"@{lead['username']}",
                    "pub_date": lead["created_at"],
                    "description": f"{reason_str} — {_make_headline(lead['text'], 220)}",
                    "content_html": body_html,
                    "image_url": single_img,
                    "category": lead["topic_label"] or ("Breakout" if lead["pool"] == "breakout" else "For You"),
                    "score": round(lead["for_you_rank"], 3),
                }
            )

    refreshed_at = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    store.set_meta(
        "x_feed_cache_json",
        json.dumps({"refreshed_epoch": time.time(), "refreshed_at": refreshed_at, "items": items}),
    )
    return {
        "count": len(items),
        "clusters": cluster_count,
        "breakout_items": breakout_count,
        "fetched": len(posts),
        "promoted_handles": len(promoted),
        "muted_handles": len(muted),
        "refreshed_at": refreshed_at,
    }


def _reformat_legacy_item_html(content_html: str) -> str:
    """Clean already-cached legacy X RSS item HTML without making any X API calls."""
    out = _fix_metric_grammar(content_html)
    out = out.replace("&amp;gt;", "&gt;").replace("&amp;lt;", "&lt;").replace("&amp;amp;", "&amp;")
    out = SELF_MEDIA_URL_RE.sub("", out)
    out = re.sub(r"<p>\s*<a\b[^>]*>\s*View on X\s*</a>\s*</p>", "", out, flags=re.I | re.S)

    # Convert bare quoted status URLs (outside href="...") into clean Quoted @handle links
    def _replace_status(m: re.Match[str]) -> str:
        start = m.start()
        prefix = out[max(0, start - 8) : start].lower()
        if "href=" in prefix or "src=" in prefix or prefix.endswith(('"', "'")):
            return m.group(0)
        q = _normalize_quoted_status_url(m.group(0))
        if not q:
            return m.group(0)
        return f'<a href="{html.escape(q["url"], quote=True)}">{html.escape(q["label"])}</a>'

    out = X_STATUS_URL_RE.sub(_replace_status, out)

    # Clean duplicate trailing <br/><a href="URL">...</a> and preserve newlines inside <li>
    def _clean_li(m: re.Match[str]) -> str:
        open_tag, body, close_tag = m.group(1), m.group(2), m.group(3)

        def _drop_dup(dm: re.Match[str]) -> str:
            href = (dm.group(1) or dm.group(2) or "").strip().rstrip("/").lower()
            prefix = body[: dm.start()].lower()
            if href and href in prefix:
                return ""
            return dm.group(0)

        cleaned_body = re.sub(
            r'<br\s*/?>\s*<a\b[^>]*href\s*=\s*(?:"([^"]*)"|\'([^\']*)\')[^>]*>.*?</a>',
            _drop_dup,
            body,
            flags=re.I | re.S,
        )
        cleaned_body = cleaned_body.replace("\r\n", "\n")
        cleaned_body = re.sub(r"\n{2,}", "<br/><br/>", cleaned_body)
        cleaned_body = cleaned_body.replace("\n", "<br/>")
        cleaned_body = re.sub(r"[ \t]{2,}", " ", cleaned_body)
        return open_tag + cleaned_body + close_tag

    out = re.sub(r"(<li\b[^>]*>)(.*?)(</li>)", _clean_li, out, flags=re.I | re.S)

    # Linkify bare external URLs inside <p>...</p> that aren't already inside an <a>
    def _clean_p(m: re.Match[str]) -> str:
        open_tag, body, close_tag = m.group(1), m.group(2), m.group(3)
        segments = re.split(r"(<a\b[^>]*>.*?</a>|<[^>]+>)", body, flags=re.I | re.S)
        rebuilt: list[str] = []
        for seg in segments:
            if not seg or seg.startswith("<"):
                rebuilt.append(seg)
            else:
                def _link_bare(bm: re.Match[str]) -> str:
                    raw_url, trailing = _split_trailing_punct(bm.group(0))
                    return (
                        f'<a href="{html.escape(raw_url, quote=True)}">{html.escape(_clean_display_url(raw_url))}</a>'
                        + trailing
                    )
                rebuilt.append(BARE_URL_RE.sub(_link_bare, seg))
        return open_tag + re.sub(r"[ \t]{2,}", " ", "".join(rebuilt)) + close_tag

    out = re.sub(r"(<p\b[^>]*>)(.*?)(</p>)", _clean_p, out, flags=re.I | re.S)

    # Drop trailing <ul> link list if every single link inside it is already in the text above
    ul_match = re.search(r"<ul>\s*((?:<li>\s*<a\b[^>]*>.*?</a>\s*</li>\s*)+)</ul>\s*$", out, flags=re.I | re.S)
    if ul_match:
        prefix_lower = out[: ul_match.start()].lower()
        hrefs = [
            (hm.group(1) or hm.group(2) or "").strip().rstrip("/").lower()
            for hm in re.finditer(r'href\s*=\s*(?:"([^"]*)"|\'([^\']*)\')', ul_match.group(1), flags=re.I)
        ]
        if hrefs and all(h in prefix_lower for h in hrefs):
            out = out[: ul_match.start()].rstrip()

    return out.strip()


def reformat_cached_x_items(store: IntelligenceStore) -> int:
    """Reformat cached X items in-place (zero X API calls)."""
    raw = store.get_meta("x_feed_cache_json", "")
    if not raw:
        return 0
    try:
        data = json.loads(raw)
    except Exception:
        return 0
    items = data.get("items") or []
    if not isinstance(items, list):
        return 0
    changed = 0
    for it in items:
        if not isinstance(it, dict):
            continue
        old_html = str(it.get("content_html") or "")
        new_html = _reformat_legacy_item_html(old_html)
        old_desc = str(it.get("description") or "")
        new_desc = _fix_metric_grammar(SELF_MEDIA_URL_RE.sub("", old_desc))
        if new_html != old_html or new_desc != old_desc:
            it["content_html"] = new_html
            it["description"] = re.sub(r"[ \t]{2,}", " ", new_desc).strip()
            changed += 1
    if changed:
        data["items"] = items
        store.set_meta("x_feed_cache_json", json.dumps(data))
    return changed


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
        cat = _xml_escape(str(it.get("category") or "For You"))
        img_url = str(it.get("image_url") or "").strip()
        enclosure = (
            f'\n    <enclosure url="{_xml_escape(img_url)}" type="image/jpeg" length="0" />'
            if img_url.startswith(("http://", "https://"))
            else ""
        )
        entries.append(
            f"  <item>\n"
            f"    <title>{_xml_escape(str(it.get('title') or ''))}</title>\n"
            f"    <link>{_xml_escape(str(it.get('link') or ''))}</link>\n"
            f'    <guid isPermaLink="false">{_xml_escape(str(it.get("id") or ""))}</guid>\n'
            f"    <pubDate>{pub}</pubDate>\n"
            f"    <dc:creator>{_xml_escape(str(it.get('author') or 'X'))}</dc:creator>\n"
            f"    <category>{cat}</category>{enclosure}\n"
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
        f"    <title>For You on X</title>{self_link}\n"
        "    <link>https://x.com</link>\n"
        "    <description>Personalized X circle + anti-slop breakout radar ranked by your RSS Scroller taste vector.</description>\n"
        "    <language>en</language>\n"
        f"    <lastBuildDate>{now_rfc}</lastBuildDate>\n"
        + "\n".join(entries)
        + "\n  </channel>\n</rss>"
    )