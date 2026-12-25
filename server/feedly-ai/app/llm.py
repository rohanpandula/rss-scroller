from __future__ import annotations

import hashlib
import json
import re
from typing import Any

import httpx
import numpy as np

from .config import Settings


def _normalize(vec: np.ndarray) -> np.ndarray:
    norm = float(np.linalg.norm(vec))
    if norm <= 1e-9:
        return vec.astype(np.float32)
    return (vec / norm).astype(np.float32)


def hash_embed(text: str, dim: int = 256) -> np.ndarray:
    """Deterministic fallback vector using hashed word unigrams & bigrams."""
    tokens = re.findall(r"[a-z0-9]+", text.lower())
    vec = np.zeros(dim, dtype=np.float32)
    if not tokens:
        return vec
    for tok in tokens:
        h = int(hashlib.blake2b(tok.encode(), digest_size=4).hexdigest(), 16)
        vec[h % dim] += 1.0 if (h & 1) == 0 else -1.0
    for i in range(len(tokens) - 1):
        bg = f"{tokens[i]}_{tokens[i+1]}"
        h = int(hashlib.blake2b(bg.encode(), digest_size=4).hexdigest(), 16)
        vec[h % dim] += 0.6 if (h & 1) == 0 else -0.6
    return _normalize(vec)


def _strip_json_fences(raw: str) -> str:
    text = raw.strip()
    if text.startswith("```"):
        text = re.sub(r"^```(?:json)?\s*", "", text)
        text = re.sub(r"\s*```$", "", text)
    start = text.find("{")
    arr_start = text.find("[")
    if arr_start != -1 and (start == -1 or arr_start < start):
        end = text.rfind("]")
        if end != -1:
            return text[arr_start : end + 1]
    if start != -1:
        end = text.rfind("}")
        if end != -1:
            return text[start : end + 1]
    return text


class LLMClient:
    def __init__(self, settings: Settings) -> None:
        self.settings = settings
        self.embed_model = settings.embed_model

    async def embed_texts(self, texts: list[str], batch_size: int = 32) -> list[np.ndarray]:
        if not texts:
            return []
        trimmed = [(t or "").strip()[:2400] or "empty" for t in texts]
        results: list[np.ndarray] = []
        async with httpx.AsyncClient(timeout=45.0) as client:
            for i in range(0, len(trimmed), batch_size):
                batch = trimmed[i : i + batch_size]
                try:
                    resp = await client.post(
                        f"{self.settings.ollama_url}/api/embed",
                        json={"model": self.embed_model, "input": batch},
                    )
                    resp.raise_for_status()
                    data = resp.json()
                    embeddings = data.get("embeddings") or []
                    if len(embeddings) == len(batch):
                        for emb in embeddings:
                            results.append(_normalize(np.asarray(emb, dtype=np.float32)))
                        continue
                except Exception:
                    pass
                for item in batch:
                    results.append(hash_embed(item))
        return results

    async def chat_text(self, system: str, user: str, max_tokens: int = 600, temperature: float = 0.2) -> str:
        messages = [
            {"role": "system", "content": system},
            {"role": "user", "content": user},
        ]
        async with httpx.AsyncClient(timeout=60.0) as client:
            if self.settings.llm_provider == "openai" and self.settings.llm_base_url:
                headers = {"Content-Type": "application/json"}
                if self.settings.llm_api_key:
                    headers["Authorization"] = f"Bearer {self.settings.llm_api_key}"
                resp = await client.post(
                    f"{self.settings.llm_base_url}/chat/completions",
                    headers=headers,
                    json={
                        "model": self.settings.llm_model,
                        "messages": messages,
                        "temperature": temperature,
                        "max_tokens": max_tokens,
                    },
                )
                resp.raise_for_status()
                return str(resp.json()["choices"][0]["message"]["content"]).strip()

            resp = await client.post(
                f"{self.settings.ollama_url}/api/chat",
                json={
                    "model": self.settings.llm_model,
                    "messages": messages,
                    "stream": False,
                    "think": False,
                    "options": {"temperature": temperature, "num_predict": max_tokens},
                },
            )
            resp.raise_for_status()
            return str(resp.json().get("message", {}).get("content", "")).strip()

    async def chat_json(self, system: str, user: str, max_tokens: int = 512, temperature: float = 0.15) -> dict[str, Any]:
        messages = [
            {"role": "system", "content": system + "\nRespond with valid JSON only."},
            {"role": "user", "content": user},
        ]
        raw = ""
        async with httpx.AsyncClient(timeout=60.0) as client:
            if self.settings.llm_provider == "openai" and self.settings.llm_base_url:
                headers = {"Content-Type": "application/json"}
                if self.settings.llm_api_key:
                    headers["Authorization"] = f"Bearer {self.settings.llm_api_key}"
                resp = await client.post(
                    f"{self.settings.llm_base_url}/chat/completions",
                    headers=headers,
                    json={
                        "model": self.settings.llm_model,
                        "messages": messages,
                        "temperature": temperature,
                        "max_tokens": max_tokens,
                        "response_format": {"type": "json_object"},
                    },
                )
                resp.raise_for_status()
                raw = str(resp.json()["choices"][0]["message"]["content"])
            else:
                resp = await client.post(
                    f"{self.settings.ollama_url}/api/chat",
                    json={
                        "model": self.settings.llm_model,
                        "messages": messages,
                        "stream": False,
                        "think": False,
                        "format": "json",
                        "options": {"temperature": temperature, "num_predict": max_tokens},
                    },
                )
                resp.raise_for_status()
                raw = str(resp.json().get("message", {}).get("content", ""))
        cleaned = _strip_json_fences(raw)
        parsed = json.loads(cleaned)
        if isinstance(parsed, list):
            return {"items": parsed}
        return parsed if isinstance(parsed, dict) else {}
