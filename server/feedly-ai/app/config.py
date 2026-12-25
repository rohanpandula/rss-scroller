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

    @classmethod
    def from_env(cls) -> "Settings":
        return cls(
            api_token=os.getenv("FEEDLY_AI_TOKEN", "").strip(),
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
        )
