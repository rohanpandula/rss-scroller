from __future__ import annotations

import html
import logging
from urllib.parse import quote_plus

import httpx

from .config import Settings

logger = logging.getLogger("rss-scroller-ai.notify")


def build_deep_link_buttons(
    public_base_url: str,
    *,
    entry_id: int | None = None,
    source_url: str = "",
    ask_prompt: str = "",
) -> list[list[dict[str, str]]]:
    row: list[dict[str, str]] = []
    base = public_base_url.rstrip("/")
    if base and entry_id is not None:
        q_part = f"&q={quote_plus(ask_prompt[:140])}" if ask_prompt else ""
        row.append({"text": "Ask AI", "url": f"{base}/open/ask?entry_id={int(entry_id)}{q_part}"})
        row.append({"text": "Open", "url": f"{base}/open/article?entry_id={int(entry_id)}"})
    if source_url.startswith(("http://", "https://")):
        row.append({"text": "Source", "url": source_url})
    return [row] if row else []


async def send_telegram_alert(
    settings: Settings,
    *,
    kind: str,
    title: str,
    one_liner: str,
    entry_id: int | None = None,
    source_url: str = "",
    ask_prompt: str = "",
) -> bool:
    if not settings.telegram_bot_token or not settings.telegram_chat_id:
        return False

    label = html.escape(kind.strip() or "RSS Scroller")
    esc_title = html.escape((title or "").strip()[:200])
    esc_line = html.escape((one_liner or "").strip()[:300])
    text = f"<b>{label}</b>\n{esc_title}"
    if esc_line:
        text += f"\n<i>{esc_line}</i>"

    payload: dict = {
        "chat_id": settings.telegram_chat_id,
        "text": text,
        "parse_mode": "HTML",
        "disable_web_page_preview": True,
    }
    buttons = build_deep_link_buttons(
        settings.public_base_url,
        entry_id=entry_id,
        source_url=source_url,
        ask_prompt=ask_prompt,
    )
    if buttons:
        payload["reply_markup"] = {"inline_keyboard": buttons}

    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            resp = await client.post(
                f"https://api.telegram.org/bot{settings.telegram_bot_token}/sendMessage",
                json=payload,
            )
            if resp.status_code >= 400:
                logger.warning("Telegram send HTTP %s", resp.status_code)
                return False
            return bool(resp.json().get("ok"))
    except Exception as exc:
        logger.warning("Telegram send failed: %s", type(exc).__name__)
        return False