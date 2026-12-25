from __future__ import annotations

from typing import Any

import numpy as np

from .llm import LLMClient
from .storage import IntelligenceStore


def build_transcript_chunks(segments: list[dict[str, Any]], window_seconds: float = 60.0) -> list[dict[str, Any]]:
    """Group transcript segments into ~60-second labeled [mm:ss] chunks."""
    if not segments:
        return []
    chunks: list[dict[str, Any]] = []
    bucket_start = float(segments[0].get("start", 0.0))
    bucket_texts: list[str] = []
    for seg in segments:
        text = str(seg.get("text") or "").strip()
        if not text:
            continue
        start = float(seg.get("start", 0.0))
        if bucket_texts and (start - bucket_start) >= window_seconds:
            mm, ss = divmod(int(bucket_start), 60)
            chunks.append({"start": bucket_start, "text": f"[{mm}:{ss:02d}] {' '.join(bucket_texts)}"})
            bucket_start = start
            bucket_texts = []
        bucket_texts.append(text)
    if bucket_texts:
        mm, ss = divmod(int(bucket_start), 60)
        chunks.append({"start": bucket_start, "text": f"[{mm}:{ss:02d}] {' '.join(bucket_texts)}"})
    return chunks


async def select_transcript_context(
    llm: LLMClient,
    segments: list[dict[str, Any]],
    question: str,
    *,
    max_chunks: int = 10,
    max_chars: int = 12000,
) -> str:
    chunks = build_transcript_chunks(segments, window_seconds=60.0)
    if not chunks:
        return ""
    if len(chunks) <= max_chunks:
        return "\n\n".join(c["text"] for c in chunks)[:max_chars]

    # Always keep first 2 intro chunks + top 8 most question-relevant chunks, ordered chronologically
    intro_indices = [0, 1]
    remaining = list(range(2, len(chunks)))
    try:
        q_vec = (await llm.embed_texts([question]))[0]
        c_vecs = await llm.embed_texts([chunks[i]["text"][:1000] for i in remaining], batch_size=32)
        scored = []
        for idx, vec in zip(remaining, c_vecs):
            if len(vec) == len(q_vec):
                scored.append((float(np.dot(q_vec, vec)), idx))
            else:
                scored.append((0.0, idx))
        scored.sort(reverse=True)
        picked = sorted(set(intro_indices + [idx for _, idx in scored[: max(1, max_chunks - 2)]]))
    except Exception:
        picked = list(range(min(max_chunks, len(chunks))))

    out_parts: list[str] = []
    total = 0
    for idx in picked:
        piece = chunks[idx]["text"]
        if total + len(piece) > max_chars and out_parts:
            break
        out_parts.append(piece)
        total += len(piece) + 2
    return "\n\n".join(out_parts)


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
    source_limit = 6500

    # If YouTube video ID exists, prefer chunked cached transcript!
    effective_vid = video_id or (article.get("youtube_video_id") if article else "")
    if effective_vid:
        yt = store.get_youtube_cache(effective_vid)
        if yt and yt.get("transcript_segments"):
            chunked = await select_transcript_context(llm, yt["transcript_segments"], question)
            if chunked:
                source_text = chunked
                source_limit = 12000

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
        f"Source Content:\n{source_text[:source_limit]}\n\n"
        f"Other Feed Articles:\n{corpus_block}\n\n"
        f"{highlight_block}"
        f"Question: {question}\n\n"
        "Answer strictly using the Source Content and Other Feed Articles above. "
        "Quote exact phrases for article_citations (include [mm:ss] timestamps for video transcripts). "
        "Only cite corpus articles actually relevant. "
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
            max_tokens=700,
            temperature=0.1,
            tier="smart",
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