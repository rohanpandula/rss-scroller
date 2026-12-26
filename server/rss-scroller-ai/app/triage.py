from __future__ import annotations

import math
import re
import time
from datetime import datetime, timezone
from typing import Any

import numpy as np

from .storage import IntelligenceStore

X_STATUS_RE = re.compile(r"https?://(?:x|twitter)\.com/([A-Za-z0-9_]{1,15})/status/", re.I)


EVENT_WEIGHTS = {
    "triage_must_read": 3.5,
    "save": 3.0,
    "ask": 2.8,
    "highlight": 2.6,
    "finish": 2.2,
    "link_click": 2.0,
    "scroll_depth": 1.8,
    "paragraph_dwell": 1.5,
    "dwell": 1.2,
    "open": 0.8,
    "triage_skim": 0.3,
    "bounce": -0.9,
    "skip": -1.6,
    "triage_skip": -3.0,
}


def effective_event_weight(event_type: str, value: float = 1.0) -> float:
    base = EVENT_WEIGHTS.get(event_type, 0.0)
    if base == 0.0:
        return 0.0
    if event_type == "scroll_depth":
        return base * max(0.0, min(1.0, value))
    if event_type == "paragraph_dwell":
        return base * min(1.0, max(0.0, value) / 25.0)
    if event_type == "dwell":
        return base * min(1.0, max(0.0, value) / 60.0)
    return base


def compute_taste_profile(store: IntelligenceStore) -> tuple[np.ndarray | None, dict[str, float]]:
    """Compute 30-day half-life semantic preference vector and per-X-handle affinity."""
    events = store.get_feedback_events(limit=2500)
    if not events:
        return None, {}

    now = time.time()
    half_life_sec = 30 * 24 * 3600.0
    pref_vec: np.ndarray | None = None
    handle_affinity: dict[str, float] = {}

    ev_article_ids = list({int(e["article_id"]) for e in events})
    ev_embs = store.load_embeddings(ev_article_ids) if ev_article_ids else {}

    for ev in events:
        etype = str(ev["event_type"])
        raw_val = ev.get("value")
        val = float(raw_val) if raw_val is not None else 1.0
        base_w = effective_event_weight(etype, val)
        if base_w == 0.0:
            continue
        age_sec = max(0.0, now - float(ev["created_at"]))
        decay = math.exp(-math.log(2) * age_sec / half_life_sec)
        w = base_w * decay
        aid = int(ev["article_id"])

        emb = ev_embs.get(aid)
        if emb is not None:
            if pref_vec is None:
                pref_vec = w * emb
            elif len(pref_vec) == len(emb):
                pref_vec = pref_vec + w * emb

        art = store.get_article(aid)
        if art:
            url = str(art.get("url") or "")
            author = str(art.get("author") or "").strip()
            m = X_STATUS_RE.search(url)
            if m:
                handle = m.group(1).lower()
                handle_affinity[handle] = handle_affinity.get(handle, 0.0) + w
            elif author.startswith("@"):
                for part in author.split(","):
                    h = part.strip().lstrip("@").lower()
                    if re.fullmatch(r"[a-z0-9_]{1,15}", h):
                        handle_affinity[h] = handle_affinity.get(h, 0.0) + w

    if pref_vec is not None:
        nrm = float(np.linalg.norm(pref_vec))
        pref_vec = pref_vec / nrm if nrm > 1e-6 else None

    return pref_vec, handle_affinity


def _age_hours(iso: str) -> float:
    try:
        ts = datetime.fromisoformat(iso.replace("Z", "+00:00")).timestamp()
        return max(0.0, (time.time() - ts) / 3600.0)
    except Exception:
        return 24.0


def compute_triage_scores(store: IntelligenceStore) -> list[dict[str, Any]]:
    articles = store.get_articles(limit=400)
    if not articles:
        return []

    article_ids = [int(a["id"]) for a in articles]
    embeddings = store.load_embeddings(article_ids)
    events = store.get_feedback_events(limit=2500)
    overrides = store.get_triage_overrides()
    clusters = store.get_clusters()

    # Cluster importance boost: multi-source stories matter more
    cluster_size_by_article: dict[int, int] = {}
    for c in clusters:
        sz = len(c["member_ids"])
        for mid in c["member_ids"]:
            cluster_size_by_article[mid] = max(cluster_size_by_article.get(mid, 1), sz)

    # Learned preference vector & per-feed engagement stats (30-day half-life)
    now = time.time()
    half_life_sec = 30 * 24 * 3600.0
    pref_vec: np.ndarray | None = None
    pos_events_count = 0
    neg_events_count = 0
    feed_pos: dict[int, float] = {}
    feed_neg: dict[int, float] = {}

    ev_article_ids = list({int(e["article_id"]) for e in events})
    ev_embs = store.load_embeddings(ev_article_ids) if ev_article_ids else {}

    for ev in events:
        etype = str(ev["event_type"])
        raw_val = ev.get("value")
        val = float(raw_val) if raw_val is not None else 1.0
        base_w = effective_event_weight(etype, val)
        if base_w == 0.0:
            continue
        age_sec = max(0.0, now - float(ev["created_at"]))
        decay = math.exp(-math.log(2) * age_sec / half_life_sec)
        w = base_w * decay
        fid = int(ev["feed_id"])
        if w > 0:
            feed_pos[fid] = feed_pos.get(fid, 0.0) + w
            pos_events_count += 1
        else:
            feed_neg[fid] = feed_neg.get(fid, 0.0) + abs(w)
            neg_events_count += 1
        emb = ev_embs.get(int(ev["article_id"]))
        if emb is not None:
            if pref_vec is None:
                pref_vec = w * emb
            elif len(pref_vec) == len(emb):
                pref_vec = pref_vec + w * emb

    if pref_vec is not None:
        nrm = float(np.linalg.norm(pref_vec))
        pref_vec = pref_vec / nrm if nrm > 1e-6 else None

    has_learned = (pos_events_count + neg_events_count) >= 3

    results: list[dict[str, Any]] = []
    for a in articles:
        from .sync_worker import is_sponsored_ad
        if is_sponsored_ad(str(a.get("title") or ""), str(a.get("url") or ""), str(a.get("plain_text") or "")):
            results.append(
                {
                    "article_id": int(a["id"]),
                    "bucket": "skip",
                    "score": 1.0,
                    "reason": "Filtered sponsored post",
                }
            )
            continue
        aid = int(a["id"])
        fid = int(a["feed_id"])
        feed_title = str(a.get("feed_title") or "this feed")
        override_bucket = overrides.get(aid)
        if override_bucket:
            fixed_score = 92.0 if override_bucket == "must_read" else (55.0 if override_bucket == "skim" else 18.0)
            results.append(
                {
                    "article_id": aid,
                    "bucket": override_bucket,
                    "score": fixed_score,
                    "reason": "Adjusted by you · retraining future rankings",
                    "user_override": True,
                }
            )
            continue

        score = 48.0
        reasons: list[str] = []

        # 1. Semantic preference alignment
        emb = embeddings.get(aid)
        if pref_vec is not None and emb is not None and len(pref_vec) == len(emb):
            sim = float(np.dot(pref_vec, emb))
            score += sim * 34.0
            if sim >= 0.22:
                reasons.append("Matches topics you save and finish")
            elif sim <= -0.18:
                reasons.append("Similar to stories you usually skip")

        # 2. Per-feed engagement (Laplace smoothed)
        p = feed_pos.get(fid, 0.0)
        ng = feed_neg.get(fid, 0.0)
        if p + ng >= 1.0:
            rate = (p + 1.5) / (p + ng + 3.0)
            score += (rate - 0.5) * 26.0
            if rate >= 0.68:
                reasons.append(f"High open rate on {feed_title}")
            elif rate <= 0.32:
                reasons.append(f"You often skip {feed_title}")

        # 3. Multi-source importance from dedupe clustering
        c_size = cluster_size_by_article.get(aid, 1)
        if c_size >= 2:
            score += min(16.0, (c_size - 1) * 7.5)
            reasons.append(f"Covered by {c_size} of your feeds")

        # 4. Reading substance & freshness
        text_len = len(a.get("plain_text") or "")
        reading_time = int(a.get("reading_time") or 1)
        if text_len >= 1800 or reading_time >= 4:
            score += 9.0
            if not reasons:
                reasons.append(f"In-depth {reading_time} min read from {feed_title}")
        elif text_len < 220 and not a.get("is_youtube"):
            score -= 8.0
            if not reasons:
                reasons.append(f"Brief link post from {feed_title}")

        age_h = _age_hours(str(a.get("published_at") or ""))
        if age_h <= 6:
            score += 7.0
        elif age_h <= 24:
            score += 3.0
        elif age_h >= 72:
            score -= 6.0

        if a.get("is_youtube"):
            score += 4.0
            if not reasons:
                reasons.append(f"New video from {feed_title}")

        score = max(1.0, min(99.0, score))

        if has_learned:
            bucket = "must_read" if score >= 64.0 else ("skim" if score >= 40.0 else "skip")
        else:
            bucket = "must_read" if score >= 60.0 else ("skim" if score >= 42.0 else "skip")

        reason_line = " · ".join(reasons[:2]) if reasons else f"Fresh story from {feed_title}"
        results.append(
            {
                "article_id": aid,
                "bucket": bucket,
                "score": round(score, 1),
                "reason": reason_line[:140],
                "user_override": False,
            }
        )

    store.save_triage_scores(results)
    return results
