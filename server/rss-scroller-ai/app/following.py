from __future__ import annotations

from typing import Any
from urllib.parse import quote_plus

import feedparser
import httpx
import numpy as np

from .exa_client import exa_search
from .llm import LLMClient
from .storage import IntelligenceStore


async def follow_story_from_article(
    store: IntelligenceStore,
    llm: LLMClient,
    article_id: int,
    *,
    track_web: bool = True,
) -> dict[str, Any]:
    article = store.get_article(article_id)
    if not article:
        raise ValueError(f"Article {article_id} not found")

    text = f"{article['title']}\n\n{(article.get('plain_text') or '')[:2200]}"
    title = article["title"]
    baseline_facts: list[str] = [title]
    entities: list[str] = []

    try:
        parsed = await llm.chat_json(
            "Extract a concise developing-story tracker from this article.",
            f"Article:\n{text}\n\n"
            'Return JSON: {"story_title": "<5-9 words>", "entities": ["..."], "baseline_facts": ["<bullet 1>", "<bullet 2>", "<bullet 3>"]}',
            max_tokens=260,
        )
        if isinstance(parsed.get("story_title"), str) and parsed["story_title"].strip():
            title = parsed["story_title"].strip()[:90]
        if isinstance(parsed.get("entities"), list):
            entities = [str(e).strip() for e in parsed["entities"] if str(e).strip()][:8]
        if isinstance(parsed.get("baseline_facts"), list):
            facts = [str(f).strip() for f in parsed["baseline_facts"] if str(f).strip()][:5]
            if facts:
                baseline_facts = facts
    except Exception:
        pass

    embs = await llm.embed_texts([f"{title}. {' '.join(entities)}. {' '.join(baseline_facts)}"])
    story = store.create_followed_story(
        title=title,
        seed_article_id=article_id,
        baseline_facts=baseline_facts,
        entities=entities,
        embedding=embs[0],
        track_web=track_web,
    )
    return _public_story(story, store)


def _public_story(story: dict[str, Any], store: IntelligenceStore) -> dict[str, Any]:
    updates = store.get_story_updates(story_id=int(story["id"]))
    return {
        "id": story["id"],
        "title": story["title"],
        "seed_article_id": story["seed_article_id"],
        "baseline_facts": story["baseline_facts"],
        "entities": story["entities"],
        "track_web": story["track_web"],
        "muted": story["muted"],
        "created_at": story["created_at"],
        "last_checked_at": story["last_checked_at"],
        "updates": updates,
        "unread_count": sum(1 for u in updates if not u["is_read"]),
    }


def list_followed_stories(store: IntelligenceStore) -> list[dict[str, Any]]:
    return [_public_story(s, store) for s in store.get_followed_stories()]


async def _fetch_google_news_candidates(query: str, limit: int = 6) -> list[dict[str, Any]]:
    url = f"https://news.google.com/rss/search?q={quote_plus(query)}&hl=en-US&gl=US&ceid=US:en"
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


async def check_followed_stories(
    store: IntelligenceStore,
    llm: LLMClient,
    exa_api_key: str = "",
) -> list[dict[str, Any]]:
    stories = [s for s in store.get_followed_stories() if not s["muted"]]
    if not stories:
        return []

    articles = store.get_articles(limit=250)
    article_ids = [int(a["id"]) for a in articles]
    embs = store.load_embeddings(article_ids)
    new_updates: list[dict[str, Any]] = []

    for story in stories:
        sid = int(story["id"])
        svec = story.get("_embedding")
        seed_id = story.get("seed_article_id")
        existing_urls = {u["article_url"] for u in store.get_story_updates(story_id=sid, include_rejected=True)}
        entities_lower = [e.lower() for e in (story.get("entities") or [])]

        candidates: list[dict[str, Any]] = []
        for a in articles:
            aid = int(a["id"])
            if seed_id is not None and aid == int(seed_id):
                continue
            if a["url"] in existing_urls:
                continue
            avec = embs.get(aid)
            cos = float(np.dot(svec, avec)) if (svec is not None and avec is not None and len(svec) == len(avec)) else 0.0
            title_l = str(a["title"]).lower()
            ent_hit = any(e in title_l for e in entities_lower if len(e) >= 3)
            if cos >= 0.62 or (cos >= 0.50 and ent_hit):
                candidates.append(a)

        if story.get("track_web"):
            web_q = f"{story['title']} {' '.join((story.get('entities') or [])[:4])}".strip()
            if exa_api_key:
                for r in await exa_search(exa_api_key, web_q, category="news", num_results=5, days_back=7, include_text=True):
                    u = str(r.get("url") or "")
                    if u and u not in existing_urls:
                        candidates.append(
                            {
                                "id": None,
                                "title": str(r.get("title") or u),
                                "url": u,
                                "feed_title": "Exa News",
                                "plain_text": str(r.get("text") or ""),
                            }
                        )
            for cand in await _fetch_google_news_candidates(web_q, limit=5):
                if cand["url"] not in existing_urls:
                    candidates.append(cand)

        facts = list(story.get("baseline_facts") or [])
        for cand in candidates[:4]:
            gate = await _check_materiality(llm, story["title"], facts, cand)
            if gate.get("material_change") and gate.get("what_changed"):
                line = str(gate["what_changed"]).strip()[:180]
                inserted = store.insert_story_update(
                    story_id=sid,
                    article_id=cand.get("id"),
                    article_title=str(cand["title"]),
                    article_url=str(cand["url"]),
                    source_title=str(cand.get("feed_title") or "News"),
                    summary_one_line=line,
                )
                if inserted:
                    new_updates.append(inserted)
                    facts.append(line)
                    facts = facts[-10:]
        store.update_followed_story(sid, baseline_facts=facts, checked=True)

    return new_updates


async def _check_materiality(
    llm: LLMClient,
    story_title: str,
    facts: list[str],
    candidate: dict[str, Any],
) -> dict[str, Any]:
    prompt = (
        f"Tracked story: {story_title}\n"
        f"Already known facts:\n- " + "\n- ".join(facts[-6:]) + "\n\n"
        f"Candidate article ({candidate.get('feed_title', '')}): {candidate['title']}\n"
        f"Excerpt: {(candidate.get('plain_text') or '')[:900]}\n\n"
        "Does this article report a MATERIAL new development (new decision, number, statement, release, "
        "or outcome), NOT merely repeating already known facts? "
        'Return JSON: {"material_change": bool, "what_changed": "<one crisp line max 20 words, empty if not material>"}'
    )
    try:
        return await llm.chat_json(
            "You filter developing news timelines strictly. Reject rehashes and duplicates.",
            prompt,
            max_tokens=140,
        )
    except Exception:
        return {"material_change": False, "what_changed": ""}
