from __future__ import annotations

import hashlib
import json
import logging
import re
import time
from dataclasses import dataclass
from typing import Any

import httpx
import numpy as np

from .config import Settings

logger = logging.getLogger("rss-scroller-ai.llm")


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


@dataclass(frozen=True)
class _ChatCandidate:
    key: str
    kind: str  # "openai" | "ollama"
    label: str
    base_url: str
    model: str
    api_key: str = ""
    host_header: str = ""
    disable_reasoning: bool = False
    timeout: float = 45.0


class LLMClient:
    def __init__(self, settings: Settings) -> None:
        self.settings = settings
        self.embed_model = settings.embed_model
        self.last_chat_backend: str = ""
        self.last_embed_backend: str = ""
        self._cooldown_until: dict[str, float] = {}
        self._office_ready_cache: tuple[float, bool] = (0.0, False)

    def _is_cooled_down(self, key: str) -> bool:
        return time.monotonic() < self._cooldown_until.get(key, 0.0)

    def _mark_failure(self, key: str, status_code: int | None = None) -> None:
        seconds = 300.0 if status_code in (401, 403) else 60.0
        self._cooldown_until[key] = time.monotonic() + seconds

    async def _ai_local_office_ready(self) -> bool:
        now = time.monotonic()
        cached_at, cached_val = self._office_ready_cache
        if now < cached_at:
            return cached_val
        s = self.settings
        if not s.ai_local_url:
            return False
        root = re.sub(r"/v1/?$", "", s.ai_local_url)
        headers: dict[str, str] = {}
        if s.ai_local_host:
            headers["Host"] = s.ai_local_host
        if s.ai_local_key:
            headers["Authorization"] = f"Bearer {s.ai_local_key}"
        ready = False
        try:
            async with httpx.AsyncClient(timeout=1.5) as client:
                resp = await client.get(f"{root}/model-status", headers=headers)
                if resp.status_code == 200:
                    data = resp.json()
                    state = str(data.get("state") or "").lower()
                    current = str(data.get("current") or "").lower()
                    ready = state in ("ready", "idle", "loaded") and ("office" in current or bool(current))
        except Exception:
            ready = False
        self._office_ready_cache = (now + 20.0, ready)
        return ready

    def _candidates(
        self,
        tier: str = "fast",
        *,
        prompt_chars: int = 0,
        office_ready: bool = True,
    ) -> list[_ChatCandidate]:
        s = self.settings
        out: list[_ChatCandidate] = []

        ai_local_cand = (
            _ChatCandidate(
                key="ai_local",
                kind="openai",
                label=f"ai.local:{s.ai_local_model}",
                base_url=s.ai_local_url,
                model=s.ai_local_model,
                api_key=s.ai_local_key,
                host_header=s.ai_local_host,
                disable_reasoning=True,  # Prevents qwen3.5 thinking from returning empty content
                timeout=45.0,
            )
            if s.ai_local_url
            else None
        )

        # Tiered cloud failovers
        vercel = (
            _ChatCandidate(
                key="vercel_chat",
                kind="openai",
                label=f"vercel:{s.vercel_chat_model}",
                base_url=s.vercel_url,
                model=s.vercel_chat_model,
                api_key=s.vercel_key,
                disable_reasoning=True,
                timeout=45.0,
            )
            if s.vercel_key and s.vercel_url
            else None
        )
        ml_fast = (
            _ChatCandidate(
                key="mixlayer_fast",
                kind="openai",
                label=f"mixlayer:{s.mixlayer_fast_model}",
                base_url=s.mixlayer_url,
                model=s.mixlayer_fast_model,
                api_key=s.mixlayer_key,
                disable_reasoning=True,
                timeout=45.0,
            )
            if s.mixlayer_key and s.mixlayer_url
            else None
        )
        ml_smart = (
            _ChatCandidate(
                key="mixlayer_smart",
                kind="openai",
                label=f"mixlayer:{s.mixlayer_smart_model}",
                base_url=s.mixlayer_url,
                model=s.mixlayer_smart_model,
                api_key=s.mixlayer_key,
                disable_reasoning=True,
                timeout=55.0,
            )
            if s.mixlayer_key and s.mixlayer_url
            else None
        )

        # Guard Tower Ollama's 4096-token window: if prompt is long and Office isn't active,
        # prefer large-context cloud DeepSeek ahead of ai.local so prompts aren't truncated.
        prefer_large_cloud = prompt_chars > 7500 and not office_ready

        if prefer_large_cloud:
            for cand in (vercel, ml_smart, ai_local_cand, ml_fast):
                if cand is not None:
                    out.append(cand)
        else:
            if ai_local_cand is not None:
                out.append(ai_local_cand)
            if tier == "smart":
                for cand in (vercel, ml_smart, ml_fast):
                    if cand is not None:
                        out.append(cand)
            else:
                for cand in (ml_fast, vercel, ml_smart):
                    if cand is not None:
                        out.append(cand)

        # 3. Legacy single OpenAI-compatible override if configured
        if s.llm_provider == "openai" and s.llm_base_url:
            out.append(
                _ChatCandidate(
                    key="legacy_openai",
                    kind="openai",
                    label=f"openai:{s.llm_model}",
                    base_url=s.llm_base_url,
                    model=s.llm_model,
                    api_key=s.llm_api_key,
                    timeout=60.0,
                )
            )

        # 4. Tower Ollama safety net
        if s.ollama_url:
            out.append(
                _ChatCandidate(
                    key="ollama",
                    kind="ollama",
                    label=f"ollama:{s.llm_model}",
                    base_url=s.ollama_url,
                    model=s.llm_model,
                    timeout=60.0,
                )
            )
        return out

    def configured_chat_chain(self, tier: str = "fast") -> list[str]:
        return [c.label for c in self._candidates(tier=tier)]

    async def embed_texts(self, texts: list[str], batch_size: int = 32) -> list[np.ndarray]:
        if not texts:
            return []
        trimmed = [(t or "").strip()[:2400] or "empty" for t in texts]
        s = self.settings

        # Try Vercel AI Gateway embeddings first if key configured and not cooled down
        if s.vercel_key and s.vercel_url and not self._is_cooled_down("vercel_embed"):
            vercel_vecs: list[np.ndarray] = []
            vercel_ok = True
            async with httpx.AsyncClient(timeout=30.0) as client:
                for i in range(0, len(trimmed), batch_size):
                    batch = trimmed[i : i + batch_size]
                    try:
                        resp = await client.post(
                            f"{s.vercel_url}/embeddings",
                            headers={
                                "Content-Type": "application/json",
                                "Authorization": f"Bearer {s.vercel_key}",
                            },
                            json={"model": s.vercel_embed_model, "input": batch},
                        )
                        if resp.status_code >= 400:
                            self._mark_failure("vercel_embed", resp.status_code)
                            logger.warning("Vercel embed HTTP %s; falling back to Ollama", resp.status_code)
                            vercel_ok = False
                            break
                        data = resp.json()
                        items = data.get("data") or []
                        if len(items) == len(batch):
                            for item in sorted(items, key=lambda x: x.get("index", 0)):
                                vercel_vecs.append(_normalize(np.asarray(item["embedding"], dtype=np.float32)))
                        else:
                            vercel_ok = False
                            break
                    except Exception as exc:
                        self._mark_failure("vercel_embed")
                        logger.warning("Vercel embed failed (%s); falling back to Ollama", type(exc).__name__)
                        vercel_ok = False
                        break
            if vercel_ok and len(vercel_vecs) == len(trimmed):
                self.embed_model = s.vercel_embed_model
                self.last_embed_backend = f"vercel:{s.vercel_embed_model}"
                return vercel_vecs

        # Fallback 1: Tower Ollama embeddings
        if s.ollama_url and not self._is_cooled_down("ollama_embed"):
            ollama_vecs: list[np.ndarray] = []
            ollama_ok = True
            async with httpx.AsyncClient(timeout=45.0) as client:
                for i in range(0, len(trimmed), batch_size):
                    batch = trimmed[i : i + batch_size]
                    try:
                        resp = await client.post(
                            f"{s.ollama_url}/api/embed",
                            json={"model": s.embed_model, "input": batch},
                        )
                        resp.raise_for_status()
                        data = resp.json()
                        embeddings = data.get("embeddings") or []
                        if len(embeddings) == len(batch):
                            for emb in embeddings:
                                ollama_vecs.append(_normalize(np.asarray(emb, dtype=np.float32)))
                        else:
                            ollama_ok = False
                            break
                    except Exception as exc:
                        self._mark_failure("ollama_embed")
                        logger.warning("Ollama embed failed (%s); falling back to hash embed", type(exc).__name__)
                        ollama_ok = False
                        break
            if ollama_ok and len(ollama_vecs) == len(trimmed):
                self.embed_model = s.embed_model
                self.last_embed_backend = f"ollama:{s.embed_model}"
                return ollama_vecs

        # Fallback 2: Deterministic hash embeddings
        self.embed_model = "hash-256"
        self.last_embed_backend = "hash-256"
        return [hash_embed(item) for item in trimmed]

    async def _call_candidate(
        self,
        cand: _ChatCandidate,
        messages: list[dict[str, str]],
        *,
        max_tokens: int,
        temperature: float,
        expect_json: bool,
    ) -> tuple[str, str]:
        async with httpx.AsyncClient(timeout=cand.timeout) as client:
            if cand.kind == "openai":
                headers: dict[str, str] = {"Content-Type": "application/json"}
                if cand.host_header:
                    headers["Host"] = cand.host_header
                if cand.api_key:
                    headers["Authorization"] = f"Bearer {cand.api_key}"
                payload: dict[str, Any] = {
                    "model": cand.model,
                    "messages": messages,
                    "temperature": temperature,
                    "max_tokens": max_tokens,
                }
                if cand.disable_reasoning:
                    payload["reasoning_effort"] = "none"
                if expect_json:
                    payload["response_format"] = {"type": "json_object"}
                resp = await client.post(
                    f"{cand.base_url}/chat/completions",
                    headers=headers,
                    json=payload,
                )
                if resp.status_code >= 400:
                    self._mark_failure(cand.key, resp.status_code)
                    raise RuntimeError(f"HTTP {resp.status_code}")
                data = resp.json()
                text = str(data["choices"][0]["message"].get("content") or "").strip()
                backend_hdr = resp.headers.get("x-ai-backend") or resp.headers.get("X-AI-Backend")
                label = f"{cand.label} ({backend_hdr})" if backend_hdr else cand.label
                return text, label

            payload = {
                "model": cand.model,
                "messages": messages,
                "stream": False,
                "think": False,
                "options": {"temperature": temperature, "num_predict": max_tokens},
            }
            if expect_json:
                payload["format"] = "json"
            resp = await client.post(f"{cand.base_url}/api/chat", json=payload)
            if resp.status_code >= 400:
                self._mark_failure(cand.key, resp.status_code)
                raise RuntimeError(f"HTTP {resp.status_code}")
            text = str(resp.json().get("message", {}).get("content") or "").strip()
            return text, cand.label

    async def chat_text(
        self,
        system: str,
        user: str,
        max_tokens: int = 600,
        temperature: float = 0.2,
        tier: str = "fast",
    ) -> str:
        messages = [
            {"role": "system", "content": system},
            {"role": "user", "content": user},
        ]
        prompt_chars = len(system) + len(user)
        office_ready = await self._ai_local_office_ready() if prompt_chars > 7500 else True
        last_err: Exception | None = None
        for cand in self._candidates(tier=tier, prompt_chars=prompt_chars, office_ready=office_ready):
            if self._is_cooled_down(cand.key):
                continue
            try:
                text, label = await self._call_candidate(
                    cand, messages, max_tokens=max_tokens, temperature=temperature, expect_json=False
                )
                if not text:
                    last_err = RuntimeError(f"{cand.label} returned empty content")
                    continue
                self.last_chat_backend = label
                return text
            except Exception as exc:
                if cand.key not in self._cooldown_until or self._cooldown_until[cand.key] <= time.monotonic():
                    self._mark_failure(cand.key)
                last_err = exc
                logger.warning("Chat candidate %s failed: %s", cand.label, type(exc).__name__)
        raise RuntimeError(f"All chat backends failed: {last_err}")

    async def chat_json(
        self,
        system: str,
        user: str,
        max_tokens: int = 512,
        temperature: float = 0.15,
        tier: str = "fast",
    ) -> dict[str, Any]:
        messages = [
            {"role": "system", "content": system + "\nRespond with valid JSON only."},
            {"role": "user", "content": user},
        ]
        prompt_chars = len(system) + len(user)
        office_ready = await self._ai_local_office_ready() if prompt_chars > 7500 else True
        last_err: Exception | None = None
        for cand in self._candidates(tier=tier, prompt_chars=prompt_chars, office_ready=office_ready):
            if self._is_cooled_down(cand.key):
                continue
            try:
                raw, label = await self._call_candidate(
                    cand, messages, max_tokens=max_tokens, temperature=temperature, expect_json=True
                )
                if not raw:
                    last_err = RuntimeError(f"{cand.label} returned empty content")
                    continue
                cleaned = _strip_json_fences(raw)
                parsed = json.loads(cleaned)
                self.last_chat_backend = label
                if isinstance(parsed, list):
                    return {"items": parsed}
                return parsed if isinstance(parsed, dict) else {}
            except json.JSONDecodeError as exc:
                last_err = exc
                logger.warning("Chat candidate %s returned invalid JSON", cand.label)
                continue
            except Exception as exc:
                if cand.key not in self._cooldown_until or self._cooldown_until[cand.key] <= time.monotonic():
                    self._mark_failure(cand.key)
                last_err = exc
                logger.warning("Chat candidate %s failed: %s", cand.label, type(exc).__name__)
        raise RuntimeError(f"All chat backends failed for JSON: {last_err}")