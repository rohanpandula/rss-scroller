from __future__ import annotations

import logging
import re
from urllib.parse import parse_qs, urlsplit
from typing import Any

import httpx

from .llm import LLMClient
from .storage import IntelligenceStore

logger = logging.getLogger("rss-scroller-ai.youtube")

CHANNEL_ID_RE = re.compile(r"(UC[A-Za-z0-9_-]{22})")


def extract_video_id(url: str) -> str | None:
    if not url:
        return None
    try:
        parts = urlsplit(url if "://" in url else "https://" + url.lstrip("/"))
    except ValueError:
        return None
    host = parts.hostname or ""
    path = parts.path.strip("/").split("/")
    if host in {"youtu.be", "www.youtu.be"}:
        vid = path[0]
    elif host == "youtube.com" or host.endswith(".youtube.com"):
        if len(path) == 2 and path[0] in {"embed", "shorts", "live"}:
            vid = path[1]
        else:
            vid = parse_qs(parts.query).get("v", [""])[0]
    else:
        return None
    return vid if re.fullmatch(r"[A-Za-z0-9_-]{11}", vid) else None


def is_youtube_short_url(url: str) -> bool:
    return extract_video_id(url) is not None and "/shorts/" in urlsplit(url).path.lower()


def parse_json3_captions(data: dict[str, Any]) -> list[dict[str, Any]]:
    """Parse YouTube json3 caption payload into normalized transcript segments."""
    segments: list[dict[str, Any]] = []
    for ev in data.get("events") or []:
        if not isinstance(ev, dict):
            continue
        segs = ev.get("segs") or []
        text = "".join(str(s.get("utf8", "")) for s in segs if isinstance(s, dict))
        text = re.sub(r"\s+", " ", text).strip()
        if not text:
            continue
        start_ms = float(ev.get("tStartMs", 0.0))
        dur_ms = float(ev.get("dDurationMs", 0.0))
        segments.append(
            {
                "start": round(start_ms / 1000.0, 2),
                "duration": round(dur_ms / 1000.0, 2),
                "text": text,
            }
        )
    return segments


def _sample_transcript_for_summary(text: str, max_chars: int = 9000) -> str:
    cleaned = text.strip()
    if len(cleaned) <= 7000:
        return cleaned
    # Sample intro, middle, and conclusion so long videos are summarized fairly
    third = max_chars // 3
    mid_start = max(0, (len(cleaned) // 2) - (third // 2))
    return (
        f"[BEGINNING]\n{cleaned[:third]}\n\n"
        f"[MIDDLE]\n{cleaned[mid_start : mid_start + third]}\n\n"
        f"[END]\n{cleaned[-third:]}"
    )


async def resolve_youtube_channel(raw_input: str) -> dict[str, str]:
    text = raw_input.strip()
    if re.fullmatch(r"UC[A-Za-z0-9_-]{22}", text):
        return {
            "channel_id": text,
            "title": text,
            "feed_url": f"https://www.youtube.com/feeds/videos.xml?channel_id={text}",
        }

    if text.startswith("@"):
        target = f"https://www.youtube.com/{text}"
    elif text.startswith(("http://", "https://")):
        target = text
    elif "youtube.com" in text or "youtu.be" in text:
        target = "https://" + text.lstrip("/")
    else:
        target = f"https://www.youtube.com/@{text.lstrip('@')}"

    async with httpx.AsyncClient(timeout=12.0, follow_redirects=True) as client:
        resp = await client.get(
            target,
            headers={
                "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                "Accept-Language": "en-US,en;q=0.9",
            },
        )
        resp.raise_for_status()
        html = resp.text

    rss_match = re.search(r"https://www\.youtube\.com/feeds/videos\.xml\?channel_id=(UC[A-Za-z0-9_-]{22})", html)
    cid = rss_match.group(1) if rss_match else None
    if not cid:
        m = re.search(r'"channelId"\s*:\s*"(UC[A-Za-z0-9_-]{22})"', html)
        cid = m.group(1) if m else None
    if not cid:
        m2 = re.search(r'"externalId"\s*:\s*"(UC[A-Za-z0-9_-]{22})"', html)
        cid = m2.group(1) if m2 else None
    if not cid:
        m3 = CHANNEL_ID_RE.search(target)
        cid = m3.group(1) if m3 else None

    if not cid:
        raise ValueError("Could not find a YouTube channel ID at that URL.")

    title_match = re.search(r'<meta\s+property="og:title"\s+content="([^"]+)"', html)
    if not title_match:
        title_match = re.search(r'"author"\s*:\s*"([^"]+)"', html)
    title = title_match.group(1).strip() if title_match else cid

    return {
        "channel_id": cid,
        "title": title,
        "feed_url": f"https://www.youtube.com/feeds/videos.xml?channel_id={cid}",
    }


def _normalize_yt_api_items(raw_items: Any) -> list[dict[str, Any]]:
    segments: list[dict[str, Any]] = []
    for item in raw_items:
        if isinstance(item, dict):
            start = float(item.get("start", 0.0))
            duration = float(item.get("duration", 0.0))
            text = str(item.get("text", "")).strip()
        else:
            start = float(getattr(item, "start", 0.0))
            duration = float(getattr(item, "duration", 0.0))
            text = str(getattr(item, "text", "")).strip()
        if text:
            segments.append({"start": start, "duration": duration, "text": text})
    return segments


def _fetch_transcript_segments(video_id: str) -> list[dict[str, Any]]:
    try:
        from youtube_transcript_api import YouTubeTranscriptApi

        api = YouTubeTranscriptApi()
        if hasattr(api, "fetch"):
            try:
                return _normalize_yt_api_items(api.fetch(video_id, languages=["en", "en-US", "en-GB"]))
            except Exception:
                if hasattr(api, "list"):
                    tlist = api.list(video_id)
                    first = next(iter(tlist), None)
                    if first is not None:
                        return _normalize_yt_api_items(first.fetch())
                return []
        raw = YouTubeTranscriptApi.get_transcript(video_id, languages=["en", "en-US", "en-GB"])
        return _normalize_yt_api_items(raw)
    except Exception:
        return []


def _pick_caption_url(info: dict[str, Any]) -> str | None:
    for bucket in (info.get("subtitles") or {}, info.get("automatic_captions") or {}):
        # Prefer English tracks first
        lang_keys = sorted(
            bucket.keys(),
            key=lambda k: (0 if k in ("en", "en-US", "en-GB") else (1 if k.startswith("en") else 2), k),
        )
        for lang in lang_keys:
            entries = bucket.get(lang) or []
            for entry in entries:
                if isinstance(entry, dict) and entry.get("ext") == "json3" and entry.get("url"):
                    return str(entry["url"])
    return None


async def _fetch_ytdlp_metadata_and_segments(video_id: str) -> tuple[int, list[dict[str, Any]]]:
    try:
        import yt_dlp

        opts = {
            "skip_download": True,
            "writesubtitles": True,
            "writeautomaticsub": True,
            "subtitleslangs": ["en.*", "en"],
            "quiet": True,
            "no_warnings": True,
            "noplaylist": True,
        }
        with yt_dlp.YoutubeDL(opts) as ydl:
            info = ydl.extract_info(f"https://www.youtube.com/watch?v={video_id}", download=False)
        if not isinstance(info, dict):
            return 0, []
        duration = int(info.get("duration") or 0)
        cap_url = _pick_caption_url(info)
        segments: list[dict[str, Any]] = []
        if cap_url:
            async with httpx.AsyncClient(timeout=15.0, follow_redirects=True) as client:
                resp = await client.get(cap_url)
                if resp.status_code < 400:
                    segments = parse_json3_captions(resp.json())
        return duration, segments
    except Exception as exc:
        logger.debug("yt-dlp fallback failed for %s: %s", video_id, type(exc).__name__)
        return 0, []


async def _fetch_duration_seconds(video_id: str) -> int:
    try:
        async with httpx.AsyncClient(timeout=10.0, follow_redirects=True) as client:
            resp = await client.get(
                f"https://www.youtube.com/watch?v={video_id}",
                headers={"User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"},
            )
            m = re.search(r'"lengthSeconds"\s*:\s*"(\d+)"', resp.text)
            return int(m.group(1)) if m else 0
    except Exception:
        return 0


async def get_or_build_youtube_summary(
    store: IntelligenceStore,
    llm: LLMClient,
    video_id: str,
    *,
    title: str = "",
    channel_title: str = "",
    fallback_description: str = "",
    url: str = "",
    force: bool = False,
) -> dict[str, Any]:
    if not force:
        cached = store.get_youtube_cache(video_id)
        if cached and cached.get("summary"):
            return cached

    # Skip YouTube Shorts by URL immediately (no scraping or LLM spend)
    if is_youtube_short_url(url):
        store.save_youtube_cache(
            video_id=video_id,
            channel_title=channel_title,
            duration_seconds=0,
            summary="YouTube Short (skipped)",
            transcript_segments=[],
            is_short=True,
        )
        return store.get_youtube_cache(video_id) or {
            "video_id": video_id,
            "channel_title": channel_title,
            "duration_seconds": 0,
            "summary": "YouTube Short (skipped)",
            "transcript_segments": [],
            "is_short": True,
        }

    # Tier 1: Fast watch-page duration + youtube-transcript-api
    duration = await _fetch_duration_seconds(video_id)
    if 0 < duration <= 65:
        store.save_youtube_cache(
            video_id=video_id,
            channel_title=channel_title,
            duration_seconds=duration,
            summary="YouTube Short (skipped)",
            transcript_segments=[],
            is_short=True,
        )
        return store.get_youtube_cache(video_id) or {
            "video_id": video_id,
            "channel_title": channel_title,
            "duration_seconds": duration,
            "summary": "YouTube Short (skipped)",
            "transcript_segments": [],
            "is_short": True,
        }

    segments = _fetch_transcript_segments(video_id)

    # Tier 2: yt-dlp metadata + in-memory json3 captions fallback
    if not segments or duration == 0:
        ytdlp_duration, ytdlp_segments = await _fetch_ytdlp_metadata_and_segments(video_id)
        if duration == 0 and ytdlp_duration > 0:
            duration = ytdlp_duration
        if 0 < duration <= 65:
            store.save_youtube_cache(
                video_id=video_id,
                channel_title=channel_title,
                duration_seconds=duration,
                summary="YouTube Short (skipped)",
                transcript_segments=[],
                is_short=True,
            )
            return store.get_youtube_cache(video_id) or {
                "video_id": video_id,
                "channel_title": channel_title,
                "duration_seconds": duration,
                "summary": "YouTube Short (skipped)",
                "transcript_segments": [],
                "is_short": True,
            }
        if not segments and ytdlp_segments:
            segments = ytdlp_segments

    transcript_text = " ".join(s["text"] for s in segments if s.get("text"))
    source_material = (
        _sample_transcript_for_summary(transcript_text)
        if transcript_text
        else fallback_description[:3000]
    )

    summary = ""
    if source_material.strip():
        kind = "transcript" if transcript_text else "description"
        try:
            summary = await llm.chat_text(
                "Summarize YouTube videos in 2-3 tight, informative sentences so the reader can immediately decide whether to watch. No fluff, no intro phrase.",
                f"Video title: {title}\nChannel: {channel_title}\nSource ({kind}):\n{source_material}",
                max_tokens=200,
                temperature=0.2,
                tier="fast",
            )
        except Exception:
            summary = source_material[:280].strip()
    else:
        summary = "Transcript unavailable — tap to watch or open in YouTube."

    store.save_youtube_cache(
        video_id=video_id,
        channel_title=channel_title,
        duration_seconds=duration,
        summary=summary,
        transcript_segments=segments,
        is_short=False,
    )
    return store.get_youtube_cache(video_id) or {
        "video_id": video_id,
        "channel_title": channel_title,
        "duration_seconds": duration,
        "summary": summary,
        "transcript_segments": segments,
        "is_short": False,
    }