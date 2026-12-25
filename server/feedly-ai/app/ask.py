from __future__ import annotations

from typing import Any

import numpy as np

from .llm import LLMClient
from .storage import IntelligenceStore


async def ask_article(
    store: IntelligenceStore,
    llm: LLMClient,
    *,
    entry_id: int | None,
    question: str,
    highlighted_passage: str = "",
    video_id: str = "",
    fallback_title: str = "",
    fallback_text: str = "",
) -> dict[str, Any]:
    article = store.get_article(entry_id) if entry_id is not None else None
    source_title = (article["title"] if article else fallback_title) or "Article"
    source_text = (article["plain_text"] if article else fallback_text) or ""

    # If YouTube video ID exists, prefer full cached transcript!
    effective_vid = video_id or (article.get("youtube_video_id") if article else "")
    if effective_vid:
        yt = store.get_youtube_cache(effective_vid)
        if yt and yt.get("transcript_segments"):
            lines = []
            for seg in yt["transcript_segments"][:220]:
                sec = int(seg.get("start", 0))
                mm, ss = divmod(sec, 60)
                lines.append(f"[{mm}:{ss:02d}] {seg.get('text', '')}")
            source_text = "\n".join(lines)

    # Pull top 5 semantically related articles from the user's own feed corpus
    corpus_candidates: list[dict[str, Any]] = []
    q_embs = await llm.embed_texts([f"{source_title}. {highlighted_passage} {question}"])
    q_vec = q_embs[0]
    all_embs = store.load_embeddings()
    scored: list[tuple[float, int]] = []
    for aid, vec in all_embs.items():
        if entry_id is not None and aid == entry_id:
            continue
        if len(vec) != len(q_vec):
            continue
        sim = float(np.dot(q_vec, vec))
        if sim >= 0.48:
            scored.append((sim, aid))
    scored.sort(reverse=True)
    for sim, aid in scored[:5]:
        other = store.get_article(aid)
        if other:
            corpus_candidates.append(
                {
                    "entry_id": int(other["id"]),
                    "feed_title": other["feed_title"],
                    "title": other["title"],
                    "excerpt": (other.get("plain_text") or "")[:500],
                    "sim": round(sim, 2),
                }
            )

    corpus_block = (
        "\n\n".join(
            f"[CORPUS #{c['entry_id']}] ({c['feed_title']}) {c['title']}\n{c['excerpt']}"
            for c in corpus_candidates
        )
        if corpus_candidates
        else "No closely related articles found in other feeds."
    )

    highlight_block = f"Highlighted passage from user:\n\"{highlighted_passage}\"\n\n" if highlighted_passage.strip() else ""

    prompt = (
        f"Source Title: {source_title}\n"
        f"Source Content:\n{source_text[:6500]}\n\n"
        f"Other Feed Articles:\n{corpus_block}\n\n"
        f"{highlight_block}"
        f"Question: {question}\n\n"
        "Answer strictly using the Source Content and Other Feed Articles above. "
        "Quote exact phrases for article_citations. Only cite corpus articles actually relevant. "
        "If the source lacks evidence to answer, say so explicitly.\n"
        "Return JSON:\n"
        "{\n"
        '  "answer": "<concise grounded answer, 2-5 sentences>",\n'
        '  "article_citations": [{"quote": "<exact short quote>", "context": "<why it supports the answer>"}],\n'
        '  "corpus_citations": [{"entry_id": 123, "feed_title": "...", "title": "...", "relevance": "<1 line>"}]\n'
        "}"
    )

    try:
        raw = await llm.chat_json(
            "You are a rigorous research analyst grounded ONLY in the provided article and RSS feed corpus. Never invent facts.",
            prompt,
            max_tokens=650,
            temperature=0.1,
        )
        answer = str(raw.get("answer") or "I couldn't extract a grounded answer from this article.").strip()
        art_cites = []
        for c in (raw.get("article_citations") or [])[:4]:
            if isinstance(c, dict) and c.get("quote"):
                art_cites.append({"quote": str(c["quote"])[:260], "context": str(c.get("context", ""))[:160]})
        valid_ids = {c["entry_id"]: c for c in corpus_candidates}
        corp_cites = []
        for c in (raw.get("corpus_citations") or [])[:4]:
            if isinstance(c, dict) and c.get("entry_id") is not None:
                try:
                    cid = int(c["entry_id"])
                except Exception:
                    continue
                if cid in valid_ids:
                    ref = valid_ids[cid]
                    corp_cites.append(
                        {
                            "entry_id": cid,
                            "feed_title": ref["feed_title"],
                            "title": ref["title"],
                            "relevance": str(c.get("relevance", ""))[:160],
                        }
                    )
        return {
            "answer": answer,
            "article_citations": art_cites,
            "corpus_citations": corp_cites,
        }
    except Exception as exc:
        return {
            "answer": f"Could not generate answer right now ({exc}).",
            "article_citations": [],
            "corpus_citations": [],
        }
