import asyncio
import os
import tempfile
import numpy as np

from app.dedupe import compute_clusters, canonical_url
from app.llm import hash_embed
from app.storage import IntelligenceStore
from app.triage import compute_triage_scores
from app.youtube import extract_video_id


class StubLLM:
    async def embed_texts(self, texts, batch_size=32):
        return [hash_embed(t) for t in texts]

    async def chat_json(self, system, user, max_tokens=512, temperature=0.15):
        return {"differs": True, "note": "Price differs: $99 vs $129"}

    async def chat_text(self, system, user, max_tokens=600, temperature=0.2):
        return "Summary."


def test_canonical_url_strips_utm():
    assert canonical_url("https://www.Example.com/post/?utm_source=rss&a=1") == "https://example.com/post?a=1"


def test_youtube_video_id_extraction():
    assert extract_video_id("https://www.youtube.com/watch?v=dQw4w9WgXcQ") == "dQw4w9WgXcQ"
    assert extract_video_id("https://youtu.be/dQw4w9WgXcQ") == "dQw4w9WgXcQ"
    assert extract_video_id("https://example.com/article") is None


def test_dedupe_clustering_and_split_constraint():
    with tempfile.TemporaryDirectory() as tmp:
        store = IntelligenceStore(os.path.join(tmp, "test.db"))
        llm = StubLLM()
        store.upsert_articles([
            {
                "id": 1, "feed_id": 10, "feed_title": "The Verge",
                "title": "Apple Launches New M5 MacBook Air",
                "url": "https://verge.com/m5-air",
                "plain_text": "Detailed review " * 120,
                "published_at": "2026-12-25T10:00:00Z", "status": "unread",
            },
            {
                "id": 2, "feed_id": 20, "feed_title": "9to5Mac",
                "title": "Apple launches new M5 MacBook Air today",
                "url": "https://9to5mac.com/m5-air",
                "plain_text": "Short summary text.",
                "published_at": "2026-12-25T11:00:00Z", "status": "unread",
            },
            {
                "id": 3, "feed_id": 30, "feed_title": "PetaPixel",
                "title": "New 35mm Film Stock Review",
                "url": "https://petapixel.com/film",
                "plain_text": "Camera film grain notes.",
                "published_at": "2026-12-25T12:00:00Z", "status": "unread",
            },
        ])
        for aid, text in [(1, "Apple M5 MacBook Air"), (2, "Apple M5 MacBook Air"), (3, "35mm Film Stock")]:
            store.save_embeddings([(aid, hash_embed(text), "stub")])

        clusters = asyncio.run(compute_clusters(store, llm, compute_divergence=True))
        assert len(clusters) == 1
        assert clusters[0]["primary_article_id"] == 1
        assert set(clusters[0]["member_ids"]) == {1, 2}
        assert "Price differs" in clusters[0]["divergence_note"]

        # Splitting removes cluster
        store.add_cluster_constraint(1, 2, "cannot_link")
        clusters_after = asyncio.run(compute_clusters(store, llm, compute_divergence=False))
        assert clusters_after == []


def test_triage_learns_from_feedback_and_overrides():
    with tempfile.TemporaryDirectory() as tmp:
        store = IntelligenceStore(os.path.join(tmp, "test.db"))
        store.upsert_articles([
            {
                "id": 1, "feed_id": 10, "feed_title": "Favorite Blog",
                "title": "Deep Dive into Swift Concurrency",
                "url": "https://fav.com/1", "plain_text": "Word " * 500,
                "published_at": "2026-12-25T10:00:00Z", "status": "unread", "reading_time": 6,
            },
            {
                "id": 2, "feed_id": 20, "feed_title": "Noisy Feed",
                "title": "Random Discount Coupon Deal",
                "url": "https://noisy.com/2", "plain_text": "Buy now.",
                "published_at": "2026-12-25T09:00:00Z", "status": "unread", "reading_time": 1,
            },
        ])
        store.save_embeddings([
            (1, np.array([1.0, 0.0, 0.0], dtype=np.float32), "stub"),
            (2, np.array([0.0, 1.0, 0.0], dtype=np.float32), "stub"),
        ])
        store.add_feedback(1, 10, "save", 1.0)
        store.add_feedback(1, 10, "finish", 1.0)
        store.add_feedback(2, 20, "triage_skip", 1.0)
        store.add_feedback(2, 20, "skip", 1.0)

        scores = {s["article_id"]: s for s in compute_triage_scores(store)}
        assert scores[1]["score"] > scores[2]["score"]
        assert scores[1]["bucket"] == "must_read"
        assert scores[2]["bucket"] == "skip"
