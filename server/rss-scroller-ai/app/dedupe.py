from __future__ import annotations

import hashlib
import re
from datetime import datetime, timezone
from typing import Any
from urllib.parse import parse_qsl, urlencode, urlparse, urlunparse

import numpy as np

from .llm import LLMClient
from .storage import IntelligenceStore

STOPWORDS = {
    "the", "a", "an", "and", "or", "but", "in", "on", "at", "to", "for", "of", "with", "by",
    "from", "as", "is", "are", "was", "were", "be", "been", "this", "that", "it", "its", "how",
    "why", "what", "when", "where", "who", "new", "now", "more", "out", "over", "into", "about",
    "after", "before", "will", "can", "may", "not", "no", "just", "all", "one", "two", "your",
}


def canonical_url(raw: str) -> str:
    try:
        parsed = urlparse(raw.strip())
        query = [(k, v) for k, v in parse_qsl(parsed.query) if not k.lower().startswith(("utm_", "ref", "fbclid", "gclid"))]
        netloc = parsed.netloc.lower().removeprefix("www.")
        path = parsed.path.rstrip("/")
        return urlunparse((parsed.scheme.lower() or "https", netloc, path, "", urlencode(sorted(query)), ""))
    except Exception:
        return raw.strip().lower()


def title_tokens(title: str) -> set[str]:
    words = re.findall(r"[a-z0-9]+", title.lower())
    return {w for w in words if len(w) > 2 and w not in STOPWORDS}


def entity_tokens(title: str) -> set[str]:
    raw = re.findall(r"\b[A-Z][A-Za-z0-9.\-]+\b", title)
    return {w.lower() for w in raw if w.lower() not in STOPWORDS and len(w) > 1}


def jaccard(a: set[str], b: set[str]) -> float:
    if not a or not b:
        return 0.0
    inter = len(a & b)
    if inter == 0:
        return 0.0
    return inter / len(a | b)


def _parse_ts(iso: str) -> float:
    try:
        return datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp()
    except Exception:
        return datetime.now(timezone.utc).timestamp()


def _article_quality_score(a: dict[str, Any]) -> float:
    text_len = len(a.get("plain_text") or "")
    score = min(text_len / 500.0, 12.0)
    if a.get("hero_image_url"):
        score += 1.5
    if (a.get("author") or "").strip():
        score += 1.0
    feed_title = (a.get("feed_title") or "").lower()
    if "hacker news" in feed_title or "hnrss" in (a.get("url") or "").lower():
        score -= 2.5
    return score


class UnionFind:
    def __init__(self, items: list[int], cannot_link: set[tuple[int, int]]) -> None:
        self.parent = {x: x for x in items}
        self.members = {x: {x} for x in items}
        self.blocked = {x: set() for x in items}
        for a, b in cannot_link:
            if a in self.parent and b in self.parent:
                self.blocked[a].add(b)
                self.blocked[b].add(a)

    def find(self, x: int) -> int:
        while self.parent[x] != x:
            self.parent[x] = self.parent[self.parent[x]]
            x = self.parent[x]
        return x

    def union(self, a: int, b: int) -> None:
        ra, rb = self.find(a), self.find(b)
        if ra != rb and self.blocked[ra].isdisjoint(self.members[rb]):
            self.parent[rb] = ra
            self.members[ra].update(self.members.pop(rb))
            self.blocked[ra].update(self.blocked.pop(rb))


async def compute_clusters(
    store: IntelligenceStore,
    llm: LLMClient,
    *,
    max_articles: int = 400,
    compute_divergence: bool = True,
) -> list[dict[str, Any]]:
    articles = store.get_articles(limit=max_articles)
    from .sync_worker import is_sponsored_ad
    articles = [
        a for a in articles
        if not is_sponsored_ad(str(a.get("title") or ""), str(a.get("url") or ""), str(a.get("plain_text") or ""))
    ]
    if len(articles) < 2:
        store.replace_clusters([])
        return []

    ids = [int(a["id"]) for a in articles]
    by_id = {int(a["id"]): a for a in articles}
    embeddings = store.load_embeddings(ids)
    cannot_link, must_link = store.get_constraints()
    divergence_cache = store.get_existing_divergence_cache()

    uf = UnionFind(ids, cannot_link)
    ts = {int(a["id"]): _parse_ts(str(a["published_at"])) for a in articles}
    toks = {int(a["id"]): title_tokens(str(a["title"])) for a in articles}
    ents = {int(a["id"]): entity_tokens(str(a["title"])) for a in articles}
    urls = {int(a["id"]): canonical_url(str(a["url"])) for a in articles}
    reasons: dict[tuple[int, int], float] = {}

    # Honor explicit user must_link constraints first
    for a, b in must_link:
        if a in by_id and b in by_id and (a, b) not in cannot_link:
            uf.union(a, b)

    # Pairwise clustering within 72h window
    n = len(ids)
    window_sec = 72 * 3600
    for i in range(n):
        id_a = ids[i]
        va = embeddings.get(id_a)
        for j in range(i + 1, n):
            id_b = ids[j]
            pair = (min(id_a, id_b), max(id_a, id_b))
            if pair in cannot_link:
                continue
            if abs(ts[id_a] - ts[id_b]) > window_sec:
                continue
            if urls[id_a] == urls[id_b] and urls[id_a]:
                uf.union(id_a, id_b)
                reasons[pair] = 1.0
                continue
            t_sim = jaccard(toks[id_a], toks[id_b])
            e_sim = jaccard(ents[id_a], ents[id_b])
            overlap = 0.7 * t_sim + 0.3 * e_sim
            vb = embeddings.get(id_b)
            cos = float(np.dot(va, vb)) if (va is not None and vb is not None and len(va) == len(vb)) else 0.0
            combined = 0.65 * cos + 0.35 * overlap
            # Never merge two posts from the exact same feed unless near-identical URL/title
            same_feed = by_id[id_a]["feed_id"] == by_id[id_b]["feed_id"]
            if same_feed and t_sim < 0.85:
                continue
            if combined >= 0.72 or t_sim >= 0.78:
                uf.union(id_a, id_b)
                reasons[pair] = combined

    groups: dict[int, list[int]] = {}
    for aid in ids:
        root = uf.find(aid)
        groups.setdefault(root, []).append(aid)

    clusters_out: list[dict[str, Any]] = []
    llm_checks = 0
    for _, members in groups.items():
        if len(members) < 2:
            continue
        # Ensure at least 2 distinct feeds or explicit must_link
        distinct_feeds = {by_id[m]["feed_id"] for m in members}
        if len(distinct_feeds) < 2 and not any((min(a, b), max(a, b)) in must_link for a in members for b in members if a != b):
            continue

        members_sorted = sorted(members, key=lambda mid: _article_quality_score(by_id[mid]), reverse=True)
        primary_id = members_sorted[0]
        div_key = ",".join(str(x) for x in sorted(members_sorted))
        cluster_id = hashlib.sha1(div_key.encode()).hexdigest()[:12]

        divergence_note = divergence_cache.get(div_key, "")
        if compute_divergence and div_key not in divergence_cache and llm_checks < 6:
            divergence_note = await _detect_divergence(llm, [by_id[m] for m in members_sorted[:3]])
            llm_checks += 1

        cluster_reason = f"{len(members_sorted)} feeds covering the same story"
        if len(distinct_feeds) == len(members_sorted):
            cluster_reason = f"{len(members_sorted)} sources reporting the same story"

        clusters_out.append(
            {
                "cluster_id": cluster_id,
                "primary_article_id": primary_id,
                "member_ids": members_sorted,
                "divergence_note": divergence_note,
                "cluster_reason": cluster_reason,
                "divergence_key": div_key,
            }
        )

    store.replace_clusters(clusters_out)
    return clusters_out


async def _detect_divergence(llm: LLMClient, articles: list[dict[str, Any]]) -> str:
    snippets = []
    for idx, a in enumerate(articles, 1):
        body = (a.get("plain_text") or "")[:900]
        snippets.append(f"[{idx}] Source: {a['feed_title']}\nTitle: {a['title']}\nExcerpt: {body}")
    prompt = (
        "Compare these reports on the same story. If they cite materially DIFFERENT numbers, prices, "
        "dates, quotes, or factual claims, write ONE crisp sentence (max 18 words) summarizing the key difference. "
        "If they broadly agree, return an empty string.\n\n"
        + "\n\n".join(snippets)
        + '\n\nReturn JSON: {"differs": bool, "note": "..."}'
    )
    try:
        data = await llm.chat_json(
            "You are a precise news editor checking factual differences across sources.",
            prompt,
            max_tokens=140,
        )
        if data.get("differs") and isinstance(data.get("note"), str):
            return data["note"].strip()[:160]
    except Exception:
        pass
    return ""
