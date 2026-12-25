from __future__ import annotations

from typing import Any
from urllib.parse import quote_plus

import feedparser
import httpx
import numpy as np

from .exa_client import exa_search
from .llm import LLMClient
from .storage import IntelligenceStore

SENSITIVITY_BASE = {
    "strict": 0.66,
    "balanced": 0.56,
    "broad": 0.48,
}


def _public_query(q: dict[str, Any], store: IntelligenceStore) -> dict[str, Any]:
    hits = store.get_watch_hits(query_id=int(q["id"]))
    return {
        "id": q["id"],
        "query_text": q["query_text"],
        "sensitivity": q["sensitivity"],
        "include_web": q["include_web"],
        "muted": q["muted"],
        "threshold_offset": round(float(q["threshold_offset"]), 3),
        "created_at": q["created_at"],
        "last_checked_at": q["last_checked_at"],
        "hit_count": len(hits),
        "unread_count": sum(1 for h in hits if not h["is_read"]),
    }


def list_watch_queries(store: IntelligenceStore) -> list[dict[str, Any]]:
    return [_public_query(q, store) for q in store.get_watch_queries()]


async def create_query(
    store: IntelligenceStore,
    llm: LLMClient,
    *,
    query_text: str,
    sensitivity: str = "balanced",
    include_web: bool = False,
) -> dict[str, Any]:
    sens = sensitivity if sensitivity in SENSITIVITY_BASE else "balanced"
    embs = await llm.embed_texts([query_text])
    created = store.create_watch_query(
        query_text=query_text.strip(),
        sensitivity=sens,
        include_web=include_web,
        embedding=embs[0],
    )
    return _public_query(created, store)


async def _fetch_web_news(query_text: str, limit: int = 6) -> list[dict[str, Any]]:
    url = f"https://news.google.com/rss/search?q={quote_plus(query_text)}&hl=en-US&gl=US&ceid=US:en"
    try:
        async with httpx.AsyncClient(timeout=10.0, follow_redirects=True) as client:
            resp = await client.get(url, headers={"User-Agent": "RSSScrollerAI/1.1"})
            resp.raise_for_status()
            parsed = feedparser.parse(resp.text)
            out = []
            for entry in parsed.entries[:limit]:
                source = ""
                if isinstance(entry.get("source"), dict):
                    source = entry["source"].get("title", "")
                out.append(
                    {
                        "id": None,
                        "title": str(entry.get("title", "")),
                        "url": str(entry.get("link", "")),
                        "feed_title": source or "Web News",
                        "plain_text": str(entry.get("summary", "")),
                    }
                )
            return out
    except Exception:
        return []


async def evaluate_watch_queries(
    store: IntelligenceStore,
    llm: LLMClient,
    exa_api_key: str = "",
) -> list[dict[str, Any]]:
    queries = [q for q in store.get_watch_queries() if not q["muted"]]
    if not queries:
        return []

    articles = store.get_articles(limit=250)
    article_ids = [int(a["id"]) for a in articles]
    embs = store.load_embeddings(article_ids)
    new_hits: list[dict[str, Any]] = []

    for q in queries:
        qid = int(q["id"])
        qvec = q.get("_embedding")
        base_thresh = SENSITIVITY_BASE.get(q["sensitivity"], 0.56)
        eff_thresh = max(0.38, min(0.84, base_thresh + float(q.get("threshold_offset", 0.0))))
        existing_urls = {h["article_url"] for h in store.get_watch_hits(query_id=qid, include_rejected=True)}
        negatives = q.get("negative_examples") or []

        candidates: list[tuple[float, dict[str, Any]]] = []
        for a in articles:
            if a["url"] in existing_urls:
                continue
            avec = embs.get(int(a["id"]))
            cos = float(np.dot(qvec, avec)) if (qvec is not None and avec is not None and len(qvec) == len(avec)) else 0.0
            if cos >= eff_thresh:
                candidates.append((cos, a))
        candidates.sort(key=lambda x: x[0], reverse=True)
        selected: list[tuple[float, dict[str, Any]]] = candidates[:6]

        if q.get("include_web"):
            if exa_api_key:
                for r in await exa_search(exa_api_key, q["query_text"], category="news", num_results=5, days_back=5, include_text=True):
                    u = str(r.get("url") or "")
                    if u and u not in existing_urls:
                        selected.append(
                            (
                                eff_thresh + 0.08,
                                {
                                    "id": None,
                                    "title": str(r.get("title") or u),
                                    "url": u,
                                    "feed_title": "Exa News",
                                    "plain_text": str(r.get("text") or ""),
                                },
                            )
                        )
            for web_item in await _fetch_web_news(q["query_text"], limit=5):
                if web_item["url"] not in existing_urls:
                    selected.append((eff_thresh + 0.05, web_item))

        for cos, cand in selected:
            verdict = await _verify_semantic_match(llm, q["query_text"], q["sensitivity"], negatives, cand)
            if verdict.get("is_match"):
                conf = float(verdict.get("confidence", cos))
                min_conf = 0.72 if q["sensitivity"] == "strict" else (0.55 if q["sensitivity"] == "balanced" else 0.42)
                if conf < min_conf:
                    continue
                reason = str(verdict.get("reason_one_line") or f"Matches '{q['query_text']}'").strip()[:160]
                hit = store.insert_watch_hit(
                    query_id=qid,
                    article_id=cand.get("id"),
                    article_title=str(cand["title"]),
                    article_url=str(cand["url"]),
                    source_title=str(cand.get("feed_title") or "News"),
                    reason_one_line=reason,
                    confidence=conf,
                )
                if hit:
                    new_hits.append(hit)
        store.update_watch_query(qid, checked=True)

    return new_hits


async def _verify_semantic_match(
    llm: LLMClient,
    query_text: str,
    sensitivity: str,
    negatives: list[str],
    candidate: dict[str, Any],
) -> dict[str, Any]:
    neg_block = ""
    if negatives:
        neg_block = "\nUser rejected these as false matches (avoid similar):\n- " + "\n- ".join(negatives[-5:])
    prompt = (
        f"Semantic watch query: \"{query_text}\"\n"
        f"Sensitivity: {sensitivity}{neg_block}\n\n"
        f"Article ({candidate.get('feed_title', '')}): {candidate['title']}\n"
        f"Excerpt: {(candidate.get('plain_text') or '')[:900]}\n\n"
        "Judge TRUE semantic relevance (not accidental keyword overlap). "
        'Return JSON: {"is_match": bool, "confidence": 0.0-1.0, "reason_one_line": "<why it matched, max 16 words>"}'
    )
    try:
        return await llm.chat_json(
            "You are a strict semantic alert filter. Only flag articles genuinely matching the user's intent.",
            prompt,
            max_tokens=140,
        )
    except Exception:
        return {"is_match": False, "confidence": 0.0, "reason_one_line": ""}
