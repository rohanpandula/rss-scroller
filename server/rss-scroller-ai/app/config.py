from __future__ import annotations

import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    api_token: str
    miniflux_url: str
    miniflux_api_key: str
    ollama_url: str
    llm_provider: str
    llm_model: str
    embed_model: str
    llm_base_url: str
    llm_api_key: str
    sync_interval_seconds: int
    db_path: str
    # Tiered multi-provider LLM & embedding routing (all optional)
    ai_local_url: str = ""
    ai_local_host: str = "ai-gateway"
    ai_local_key: str = ""
    ai_local_model: str = "local-model"
    vercel_url: str = "https://ai-gateway.vercel.sh/v1"
    vercel_key: str = ""
    vercel_chat_model: str = "deepseek/deepseek-v4.1-flash"
    vercel_embed_model: str = "openai/text-embedding-3-small"
    mixlayer_url: str = "https://models.mixlayer.ai/v1"
    mixlayer_key: str = ""
    mixlayer_fast_model: str = "qwen/qwen3.5-4b-free"
    mixlayer_smart_model: str = "deepseek/deepseek-v4.1-flash"
    # Optional Telegram alert delivery + public deep-link base URL
    telegram_bot_token: str = ""
    telegram_chat_id: str = ""
    public_base_url: str = ""
    # Optional Exa semantic web search / discovery / contents API
    exa_api_key: str = ""
    # Optional X API v2 Trending AI feed
    x_bearer_token: str = ""
    x_list_id: str = ""
    x_follow_username: str = ""
    x_handles: str = ""
    x_refresh_minutes: int = 60

    @classmethod
    def from_env(cls) -> "Settings":
        token = os.getenv("RSS_SCROLLER_AI_TOKEN", "").strip() or os.getenv("FEEDLY_AI_TOKEN", "").strip()
        return cls(
            api_token=token,
            miniflux_url=os.getenv("MINIFLUX_URL", "http://miniflux:8080").rstrip("/"),
            miniflux_api_key=os.getenv("MINIFLUX_API_KEY", "").strip(),
            ollama_url=os.getenv("OLLAMA_URL", "http://host.docker.internal:11434").rstrip("/"),
            llm_provider=os.getenv("LLM_PROVIDER", "ollama").strip().lower(),
            llm_model=os.getenv("LLM_MODEL", "qwen3.5:9b").strip(),
            embed_model=os.getenv("EMBED_MODEL", "nomic-embed-text").strip(),
            llm_base_url=os.getenv("LLM_BASE_URL", "").rstrip("/"),
            llm_api_key=os.getenv("LLM_API_KEY", "").strip(),
            sync_interval_seconds=max(60, int(os.getenv("SYNC_INTERVAL_SECONDS", "300"))),
            db_path=os.getenv("DB_PATH", "/data/intelligence.db"),
            ai_local_url=os.getenv("AI_LOCAL_URL", "").rstrip("/"),
            ai_local_host=os.getenv("AI_LOCAL_HOST", "ai-gateway").strip(),
            ai_local_key=os.getenv("AI_LOCAL_KEY", "").strip(),
            ai_local_model=os.getenv("AI_LOCAL_MODEL", "local-model").strip(),
            vercel_url=os.getenv("VERCEL_AI_GATEWAY_URL", "https://ai-gateway.vercel.sh/v1").rstrip("/"),
            vercel_key=os.getenv("VERCEL_AI_GATEWAY_KEY", "").strip(),
            vercel_chat_model=os.getenv("VERCEL_CHAT_MODEL", "deepseek/deepseek-v4.1-flash").strip(),
            vercel_embed_model=os.getenv("VERCEL_EMBED_MODEL", "openai/text-embedding-3-small").strip(),
            mixlayer_url=os.getenv("MIXLAYER_BASE_URL", "https://models.mixlayer.ai/v1").rstrip("/"),
            mixlayer_key=os.getenv("MIXLAYER_API_KEY", "").strip(),
            mixlayer_fast_model=os.getenv("MIXLAYER_FAST_MODEL", "qwen/qwen3.5-4b-free").strip(),
            mixlayer_smart_model=os.getenv("MIXLAYER_SMART_MODEL", "deepseek/deepseek-v4.1-flash").strip(),
            telegram_bot_token=os.getenv("TELEGRAM_BOT_TOKEN", "").strip(),
            telegram_chat_id=os.getenv("TELEGRAM_CHAT_ID", "").strip(),
            public_base_url=os.getenv("PUBLIC_BASE_URL", "").rstrip("/"),
            exa_api_key=os.getenv("EXA_API_KEY", "").strip(),
            x_bearer_token=os.getenv("X_API_BEARER_TOKEN", "").strip(),
            x_list_id=os.getenv("X_LIST_ID", "").strip(),
            x_follow_username=os.getenv("X_FOLLOW_USERNAME", "").strip().lstrip("@"),
            x_handles=os.getenv("X_HANDLES", "").strip(),
            x_refresh_minutes=max(15, int(os.getenv("X_REFRESH_MINUTES", "60"))),
        )