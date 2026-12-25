from __future__ import annotations

import re
from typing import Any

import httpx

from .llm import LLMClient
from .storage import IntelligenceStore

VIDEO_ID_RE = re.compile(r"(?:v=|youtu\.be/|/embed/|/shorts/|/live/)([A-Za-z0-9_-]{11})")
CHANNEL_ID_RE = re.compile(r"(UC[A-Za-z0-9_-]{22})")


def extract_video_id(url: str) -> str | None:
    if not url:
        return None
    m = VIDEO_ID_RE.search(url)
    return m.group(1) if m else None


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

    # Try canonical RSS link first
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


def _fetch_transcript_segments(video_id: str) -> list[dict[str, Any]]:
    try:
        from youtube_transcript_api import YouTubeTranscriptApi

        # Handle v1.x instance API and legacy 0.6.x classmethod API cleanly
        api = YouTubeTranscriptApi()
        if hasattr(api, "fetch"):
            fetched = api.fetch(video_id, languages=["en", "en-US", "en-GB"])
            segments = []
            for item in fetched:
                segments.append(
                    {
                        "start": float(getattr(item, "start", 0.0)),
                        "duration": float(getattr(item, "duration", 0.0)),
                        "text": str(getattr(item, "text", "")).strip(),
                    }
                )
            return segments
        raw = YouTubeTranscriptApi.get_transcript(video_id, languages=["en", "en-US", "en-GB"])
        return [
            {
                "start": float(s.get("start", 0.0)),
                "duration": float(s.get("duration", 0.0)),
                "text": str(s.get("text", "")).strip(),
            }
            for s in raw
        ]
    except Exception:
        return []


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
    force: bool = False,
) -> dict[str, Any]:
    if not force:
        cached = store.get_youtube_cache(video_id)
        if cached and cached.get("summary"):
            return cached

    duration = await _fetch_duration_seconds(video_id)
    segments = _fetch_transcript_segments(video_id)
    transcript_text = " ".join(s["text"] for s in segments if s.get("text"))
    source_material = transcript_text[:7000] if transcript_text else fallback_description[:3000]

    summary = ""
    if source_material.strip():
        kind = "transcript" if transcript_text else "description"
        try:
            summary = await llm.chat_text(
                "Summarize YouTube videos in 2-3 tight, informative sentences so the reader can immediately decide whether to watch. No fluff, no intro phrase.",
                f"Video title: {title}\nChannel: {channel_title}\nSource ({kind}):\n{source_material}",
                max_tokens=180,
                temperature=0.2,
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
    )
    return store.get_youtube_cache(video_id) or {
        "video_id": video_id,
        "channel_title": channel_title,
        "duration_seconds": duration,
        "summary": summary,
        "transcript_segments": segments,
    }
