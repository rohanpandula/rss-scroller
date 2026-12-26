import asyncio
import os
import tempfile
import numpy as np

from app.ask import ask_article, build_transcript_chunks, select_transcript_context
from app.config import Settings
from app.dedupe import compute_clusters, canonical_url
from app.llm import LLMClient, hash_embed
from app.storage import IntelligenceStore
from app.triage import compute_taste_profile, compute_triage_scores
from app.youtube import extract_video_id, is_youtube_short_url, parse_json3_captions
from app.discovery import _exa_results_to_candidates
from app.exa_client import exa_find_similar, exa_get_contents, exa_search
from app.x_feed import chunk_handle_queries, expand_tweet_urls, is_slop_post, passes_breakout_gate, render_x_rss
from app.main import build_deep_link_url
from app.notify import build_deep_link_buttons


class StubLLM:
    def __init__(self):
        self.calls = []

    async def embed_texts(self, texts, batch_size=32):
        return [hash_embed(t) for t in texts]

    async def chat_json(self, system, user, max_tokens=512, temperature=0.15, tier="fast"):
        self.calls.append(tier)
        if "article_citations" in user:
            return {
                "answer": "Battery lasts 18 hours [12:00].",
                "article_citations": [{"quote": "[12:00] Battery lasts 18 hours", "context": "battery test"}],
                "corpus_citations": [],
            }
        return {"differs": True, "note": "Price differs: $99 vs $129"}

    async def chat_text(self, system, user, max_tokens=600, temperature=0.2, tier="fast"):
        self.calls.append(tier)
        return "Summary."


def test_canonical_url_strips_utm():
    assert canonical_url("https://www.Example.com/post/?utm_source=rss&a=1") == "https://example.com/post?a=1"


def test_youtube_video_id_extraction():
    assert extract_video_id("https://www.youtube.com/watch?v=dQw4w9WgXcQ") == "dQw4w9WgXcQ"
    assert extract_video_id("https://youtu.be/dQw4w9WgXcQ") == "dQw4w9WgXcQ"
    assert extract_video_id("https://example.com/article") is None


def test_parse_json3_captions():
    payload = {
        "events": [
            {"tStartMs": 1000, "dDurationMs": 2500, "segs": [{"utf8": "Hello "}, {"utf8": "world\n"}]},
            {"tStartMs": 4000, "dDurationMs": 1000, "segs": [{"utf8": "   "}]},
            {"tStartMs": 5200, "dDurationMs": 1800, "segs": [{"utf8": "Next line"}]},
        ]
    }
    segs = parse_json3_captions(payload)
    assert segs == [
        {"start": 1.0, "duration": 2.5, "text": "Hello world"},
        {"start": 5.2, "duration": 1.8, "text": "Next line"},
    ]


def test_llm_chat_chain_order_and_cooldown():
    s = Settings(
        api_token="t",
        miniflux_url="http://miniflux:8080",
        miniflux_api_key="k",
        ollama_url="http://ollama:11434",
        llm_provider="ollama",
        llm_model="qwen3.5:9b",
        embed_model="nomic-embed-text",
        llm_base_url="",
        llm_api_key="",
        sync_interval_seconds=300,
        db_path=":memory:",
        ai_local_url="http://ai-gateway/v1",
        ai_local_host="ai-gateway",
        ai_local_key="sw",
        ai_local_model="local-model",
        vercel_url="https://ai-gateway.vercel.sh/v1",
        vercel_key="vkey",
        vercel_chat_model="deepseek/deepseek-v4.1-flash",
        mixlayer_url="https://models.mixlayer.ai/v1",
        mixlayer_key="mkey",
        mixlayer_fast_model="qwen/qwen3.5-4b-free",
        mixlayer_smart_model="deepseek/deepseek-v4.1-flash",
    )
    client = LLMClient(s)
    assert client.configured_chat_chain("fast") == [
        "ai.local:local-model",
        "mixlayer:qwen/qwen3.5-4b-free",
        "vercel:deepseek/deepseek-v4.1-flash",
        "mixlayer:deepseek/deepseek-v4.1-flash",
        "ollama:qwen3.5:9b",
    ]
    assert client.configured_chat_chain("smart") == [
        "ai.local:local-model",
        "vercel:deepseek/deepseek-v4.1-flash",
        "mixlayer:deepseek/deepseek-v4.1-flash",
        "mixlayer:qwen/qwen3.5-4b-free",
        "ollama:qwen3.5:9b",
    ]
    client._mark_failure("vercel_chat", 401)
    assert client._is_cooled_down("vercel_chat") is True
    assert client._is_cooled_down("ai_local") is False

    # Long prompts promote large-context cloud DeepSeek ahead of ai.local when Office isn't active
    long_chain = [c.label for c in client._candidates("smart", prompt_chars=9000, office_ready=False)]
    assert long_chain[0] == "vercel:deepseek/deepseek-v4.1-flash"
    assert long_chain[1] == "mixlayer:deepseek/deepseek-v4.1-flash"
    assert long_chain[2] == "ai.local:local-model"


def test_youtube_shorts_and_deep_links_and_prefs():
    assert is_youtube_short_url("https://www.youtube.com/shorts/abc12345678") is True
    assert is_youtube_short_url("https://www.youtube.com/watch?v=abc12345678") is False

    dl = build_deep_link_url("ask", {"entry_id": "42", "q": "Key facts?", "evil": "x"})
    assert dl == "rssscroller://ask?entry_id=42&q=Key+facts%3F"
    btns = build_deep_link_buttons("https://example.com", entry_id=42, source_url="https://news.ycombinator.com", ask_prompt="Why?")
    assert btns[0][0]["text"] == "Ask AI"
    assert "open/ask?entry_id=42" in btns[0][0]["url"]

    with tempfile.TemporaryDirectory() as tmp:
        st = IntelligenceStore(os.path.join(tmp, "p.db"))
        st.save_preferences({"hideYouTubeShorts": True, "density": "compact"})
        assert st.get_preferences() == {"hideYouTubeShorts": True, "density": "compact"}


def test_exa_disabled_and_candidate_conversion():
    assert asyncio.run(exa_search("", "watchmaking")) == []
    assert asyncio.run(exa_find_similar("", "https://daringfireball.net")) == []
    assert asyncio.run(exa_get_contents("", ["https://daringfireball.net"])) == {}
    cands = _exa_results_to_candidates(
        [
            {"url": "https://example.com/post-1", "title": "Post 1"},
            {"url": "https://example.com/post-2", "title": "Post 2"},
            {"url": "https://other.blog/hello", "title": "Other Blog"},
        ],
        "Similar",
    )
    assert len(cands) == 2
    assert cands[0]["site_url"] == "https://example.com"
    assert cands[1]["site_url"] == "https://other.blog"


def test_x_feed_helpers():
    queries = chunk_handle_queries(["karpathy", "sama", "simonw", "swyx", "AnthropicAI", "OpenAI", "GoogleDeepMind", "huggingface"], max_len=110)
    assert len(queries) >= 2
    assert all(q.endswith(") -is:retweet -is:reply lang:en") for q in queries)
    text, links = expand_tweet_urls(
        {
            "text": "New paper https://t.co/abc123",
            "entities": {"urls": [{"url": "https://t.co/abc123", "expanded_url": "https://arxiv.org/abs/1234.5678"}]},
        }
    )
    assert "https://arxiv.org/abs/1234.5678" in text
    assert links == ["https://arxiv.org/abs/1234.5678"]
    xml = render_x_rss(
        [{"id": "1", "title": "A & B <test>", "link": "https://x.com/a/status/1", "author": "@a", "description": "desc", "content_html": "<p>Hi]]>bye</p>"}],
        self_url="https://example.com/x/feed.xml",
    )
    assert "A &amp; B &lt;test&gt;" in xml
    assert "]]]]><![CDATA[>" in xml


def test_for_you_slop_filter_breakout_gate_and_handle_affinity():
    assert is_slop_post("you may need to save this\nClaude - coding") is True
    assert is_slop_post("@grok watch this explode") is True
    assert is_slop_post("Released open-weights 32B coding model with full benchmarks on SWE-bench.") is False

    assert passes_breakout_gate({"text": "Great release with weights", "followers": 1000, "likes": 500, "bookmarks": 0, "retweets": 10}) is False
    assert passes_breakout_gate({"text": "Great release with weights", "followers": 25000, "likes": 400, "bookmarks": 50, "retweets": 20}) is True
    assert passes_breakout_gate({"text": "bookmark this thread", "followers": 50000, "likes": 1000, "bookmarks": 500, "retweets": 100}) is False

    with tempfile.TemporaryDirectory() as tmp:
        st = IntelligenceStore(os.path.join(tmp, "taste.db"))
        st.upsert_articles([
            {"id": 101, "feed_id": 17, "title": "Cool chip", "url": "https://x.com/karpathy/status/12345", "author": "@karpathy", "plain_text": "LLM", "published_at": "2026-12-25T10:00:00Z"},
            {"id": 102, "feed_id": 17, "title": "Spam", "url": "https://x.com/noisyacct/status/999", "author": "@noisyacct", "plain_text": "Spam", "published_at": "2026-12-25T10:00:00Z"},
        ])
        st.save_embeddings([(101, np.array([1.0, 0.0], dtype=np.float32), "stub")])
        st.add_feedback(101, 17, "save", 1.0)
        st.add_feedback(102, 17, "triage_skip", 1.0)
        pref, affinity = compute_taste_profile(st)
        assert pref is not None and pref[0] > 0.9
        assert affinity.get("karpathy", 0) > 2.0
        assert affinity.get("noisyacct", 0) <= -2.5


def test_chunked_youtube_transcript_retrieval():
    segments = [
        {"start": float(i * 60), "duration": 5.0, "text": f"Topic segment number {i} discussing camera lens."}
        for i in range(18)
    ]
    segments[12]["text"] = "Battery life test lasted 18 hours of continuous video playback."
    chunks = build_transcript_chunks(segments, window_seconds=60.0)
    assert len(chunks) == 18

    llm = StubLLM()
    ctx = asyncio.run(select_transcript_context(llm, segments, "How long did battery life last?"))
    assert "[0:00]" in ctx
    assert "[12:00]" in ctx
    assert "Battery life test" in ctx

    with tempfile.TemporaryDirectory() as tmp:
        store = IntelligenceStore(os.path.join(tmp, "test.db"))
        store.save_youtube_cache("vid12345678", "Test Channel", 1080, "Summary", segments)
        res = asyncio.run(ask_article(store, llm, entry_id=None, question="battery life?", video_id="vid12345678"))
        assert "18 hours" in res["answer"]
        assert llm.calls[-1] == "smart"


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


def test_pairing_codes_single_use_and_expiry():
    import hashlib
    import time

    with tempfile.TemporaryDirectory() as tmp:
        st = IntelligenceStore(os.path.join(tmp, "pair.db"))
        code_hash = hashlib.sha256(b"AbCdEfGh12345678").hexdigest()
        expires_at = st.create_pairing_code(code_hash, ttl_seconds=600)
        assert expires_at > time.time()
        # Succeeds once
        assert st.consume_pairing_code(code_hash) is True
        # Replay rejected
        assert st.consume_pairing_code(code_hash) is False

        # Expired code rejected
        expired_hash = hashlib.sha256(b"ExpiredCode123456").hexdigest()
        st.create_pairing_code(expired_hash, ttl_seconds=-10)
        assert st.consume_pairing_code(expired_hash) is False

    dl = build_deep_link_url("pair", {"server": "https://example.com", "code": "AbCdEfGh12345678"})
    assert dl == "rssscroller://pair?server=https%3A%2F%2Fexample.com&code=AbCdEfGh12345678"

    dl_bad = build_deep_link_url("pair", {"server": "javascript:alert(1)", "code": "bad"})
    assert dl_bad == "rssscroller://pair"


def test_behavioral_signals_weight_scroll_paragraph_highlight_links_and_bounce():
    from app.triage import effective_event_weight

    assert effective_event_weight("scroll_depth", 0.9) > effective_event_weight("scroll_depth", 0.25)
    assert effective_event_weight("paragraph_dwell", 30.0) > effective_event_weight("paragraph_dwell", 5.0)
    assert effective_event_weight("highlight", 1.0) > 2.0
    assert effective_event_weight("link_click", 1.0) > 1.5
    assert effective_event_weight("ask", 1.0) > 2.0
    assert effective_event_weight("bounce", 2.0) < 0

    with tempfile.TemporaryDirectory() as tmp:
        store = IntelligenceStore(os.path.join(tmp, "behav.db"))
        store.upsert_articles([
            {
                "id": 1, "feed_id": 10, "feed_title": "Deep Read Blog",
                "title": "Long-form Systems Essay", "url": "https://deep.example/1",
                "plain_text": "Systems " * 300, "published_at": "2026-12-25T10:00:00Z",
                "status": "unread", "reading_time": 5,
            },
            {
                "id": 2, "feed_id": 20, "feed_title": "Clickbait Feed",
                "title": "Quick Bounce Headline", "url": "https://bounce.example/2",
                "plain_text": "Short " * 300, "published_at": "2026-12-25T10:00:00Z",
                "status": "unread", "reading_time": 5,
            },
        ])
        store.save_embeddings([
            (1, np.array([1.0, 0.0, 0.0], dtype=np.float32), "stub"),
            (2, np.array([0.0, 1.0, 0.0], dtype=np.float32), "stub"),
        ])
        store.add_feedback(1, 10, "scroll_depth", 0.95)
        store.add_feedback(1, 10, "paragraph_dwell", 22.0)
        store.add_feedback(1, 10, "highlight", 1.0)
        store.add_feedback(1, 10, "link_click", 1.0)
        store.add_feedback(2, 20, "bounce", 2.0)
        store.add_feedback(2, 20, "bounce", 1.5)

        scores = {s["article_id"]: s for s in compute_triage_scores(store)}
        assert scores[1]["score"] > scores[2]["score"]


def test_discussion_parsers_and_hn_tree_flattening():
    from app.discussions import extract_hn_id, extract_reddit_url, flatten_hn_tree

    assert extract_hn_id("https://example.com/a", "https://news.ycombinator.com/item?id=51049398") == "51049398"
    assert extract_hn_id("https://news.ycombinator.com/item?id=42000001", "") == "42000001"
    assert extract_hn_id("https://example.com/blog", "") is None

    assert (
        extract_reddit_url("https://old.reddit.com/r/swift/comments/abc123/cool_post/?utm_source=x", "")
        == "https://www.reddit.com/r/swift/comments/abc123/cool_post"
    )
    assert extract_reddit_url("https://example.com/blog", "") is None

    tree = [
        {
            "id": 1,
            "author": "pg",
            "text": "<p>Great point &amp; well argued.</p><p>Second line.</p>",
            "created_at": "2026-12-25T10:00:00Z",
            "points": 10,
            "children": [
                {
                    "id": 2,
                    "author": "alice",
                    "text": "",
                    "children": [
                        {
                            "id": 3,
                            "author": "bob",
                            "text": "<p>Nested reply</p>",
                            "created_at": "2026-12-25T10:05:00Z",
                            "children": [],
                        }
                    ],
                }
            ],
        }
    ]
    flat = flatten_hn_tree(tree, op_author="pg")
    assert len(flat) == 2
    assert flat[0]["is_op"] is True
    assert flat[0]["depth"] == 0
    assert "Great point & well argued." in flat[0]["text"]
    assert "Second line." in flat[0]["text"]
    assert flat[1]["author"] == "bob"
    assert flat[1]["depth"] == 1


def test_og_image_extraction_storage_preserve_and_x_media():
    from app.extractor import extract_og_image_from_html
    from app.x_feed import _normalize_tweets

    html_doc = """
    <html><head>
      <meta property="og:image" content="/images/cover.jpg">
      <meta property="og:image:secure_url" content="https://cdn.example.com/secure.jpg">
    </head></html>
    """
    assert extract_og_image_from_html(html_doc, base_url="https://blog.example.com/post") == "https://cdn.example.com/secure.jpg"
    assert extract_og_image_from_html('<meta property="og:image" content="/hero.png">', base_url="https://blog.example.com/a/b") == "https://blog.example.com/hero.png"
    assert extract_og_image_from_html('<meta property="og:image" content="https://blog.example.com/favicon.ico">', base_url="https://blog.example.com") == ""

    with tempfile.TemporaryDirectory() as tmp:
        st = IntelligenceStore(os.path.join(tmp, "hero.db"))
        st.upsert_articles([{"id": 1, "feed_id": 2, "title": "HN Story", "url": "https://example.com/1", "hero_image_url": ""}])
        assert st.update_article_hero_image(1, "https://example.com/og.jpg") is True
        # Subsequent Miniflux upsert with empty hero_image_url must NOT wipe the enriched URL
        st.upsert_articles([{"id": 1, "feed_id": 2, "title": "HN Story", "url": "https://example.com/1", "hero_image_url": ""}])
        assert st.get_hero_images()["1"] == "https://example.com/og.jpg"

    payload = {
        "data": [{
            "id": "123",
            "author_id": "u1",
            "text": "Testing a huge new open-weights release with full benchmark tables and code!",
            "public_metrics": {"like_count": 400, "retweet_count": 50, "quote_count": 5, "bookmark_count": 80},
            "attachments": {"media_keys": ["3_999"]},
        }],
        "includes": {
            "users": [{"id": "u1", "username": "karpathy", "name": "Andrej", "public_metrics": {"followers_count": 100000}}],
            "media": [{"media_key": "3_999", "type": "photo", "url": "https://pbs.twimg.com/media/abc.jpg"}],
        },
    }
    posts = _normalize_tweets(payload, pool="circle")
    assert len(posts) == 1
    assert posts[0]["image_url"] == "https://pbs.twimg.com/media/abc.jpg"

def test_split_across_bridge_and_feedback_wire_keys(monkeypatch):
    from app import main
    store = IntelligenceStore(":memory:")
    monkeypatch.setattr(main, "store", store)
    store.upsert_articles([
        {"id": i, "feed_id": i, "title": "Satellite launch", "url": "https://example.org/news"}
        for i in (1, 2, 3)
    ])
    payload = main.DedupeFeedbackRequest(article_id=1, other_article_id=2, action="split")
    clusters = asyncio.run(main.dedupe_feedback(payload))["clusters"]
    assert clusters == store.get_clusters()
    assert len(clusters) == 1 and clusters[0]["reason"]
    assert not {1, 2}.issubset(clusters[0]["member_ids"])


def test_reingest_preserves_enrichment_and_invalidates_changed_vectors():
    store = IntelligenceStore(":memory:")
    row = dict(id=1, feed_id=1, title="First", url="https://example.org/a", plain_text="snippet")
    store.upsert_articles([row])
    text = "article " * 900
    assert store.update_article_full_text(1, text)
    store.update_article_hero_image(1, "https://example.org/a.jpg")
    minutes = store.get_article(1)["reading_time"]
    store.save_embeddings([(1, hash_embed(text), "test")])
    assert store.upsert_articles([{**row, "starred": True}]) == []
    assert store.get_article(1)["plain_text"] == text
    assert store.get_article(1)["reading_time"] == minutes
    assert 1 in store.load_embeddings()
    store.upsert_articles([{**row, "title": "Changed"}])
    assert 1 not in store.load_embeddings()
    store.upsert_articles([{**row, "url": "https://example.org/b"}])
    new = store.get_article(1)
    assert new["plain_text"] == "snippet" and not new["full_text_fetched"]
    assert not new["hero_image_url"] and not new["hero_checked"]


def test_video_id_requires_host_and_exact_id():
    assert extract_video_id("https://example.org/?url=youtu.be/abc12345678") is None
    assert extract_video_id("https://notyoutube.com/watch?v=abc12345678") is None
    assert extract_video_id("https://youtube.com/watch?v=abc123456789") is None
    assert extract_video_id("https://M.YouTube.com/live/abc12345678") == "abc12345678"


def test_manual_sync_reports_failed_pull(monkeypatch):
    import pytest
    from app import main

    async def failed(*args, **kwargs):
        return {"pull_failed": True}
    monkeypatch.setattr(main, "run_sync_cycle", failed)
    with pytest.raises(main.HTTPException) as error:
        asyncio.run(main.sync_now())
    assert error.value.status_code == 502


def test_unconfigured_pairing_does_not_consume_code(monkeypatch):
    import pytest
    from types import SimpleNamespace
    from app import main

    monkeypatch.setattr(main, "settings", SimpleNamespace(miniflux_api_key="", api_token=""))
    monkeypatch.setattr(main.store, "consume_pairing_code", lambda _: pytest.fail("code consumed"))
    request = SimpleNamespace(headers={}, client=None)
    with pytest.raises(main.HTTPException) as error:
        asyncio.run(main.pair_redeem(main.PairRedeemRequest(code="abcdefgh12345678"), request))
    assert error.value.status_code == 503


def test_x_feed_url_cleaning_and_grammar():
    from app.x_feed import _make_headline, _metrics_line, extract_tweet_parts, reformat_cached_x_items
    import json

    tweet = {
        "id": "2136891322493776084",
        "text": "Finally got @buk57 @ https://t.co/fly 😂 https://t.co/vid https://t.co/quote",
        "entities": {
            "urls": [
                {"url": "https://t.co/fly", "expanded_url": "https://fly.pieter.com"},
                {"url": "https://t.co/vid", "expanded_url": "https://x.com/levelsio/status/2136891322493776084/video/1"},
                {"url": "https://t.co/quote", "expanded_url": "https://twitter.com/levelsio/status/2136856156303917226"},
            ]
        },
    }
    text, ext_links, quoted_links = extract_tweet_parts(tweet)
    assert "/video/1" not in text
    assert "twitter.com/levelsio/status" not in text
    assert "https://fly.pieter.com" in text
    assert ext_links == ["https://fly.pieter.com"]
    assert len(quoted_links) == 1
    assert quoted_links[0]["label"] == "Quoted @levelsio"
    assert quoted_links[0]["url"] == "https://x.com/levelsio/status/2136856156303917226"

    assert _metrics_line({"likes": 1, "retweets": 1, "bookmarks": 1}) == "1 like · 1 repost · 1 bookmark"
    assert _metrics_line({"likes": 14, "retweets": 1, "bookmarks": 3}) == "14 likes · 1 repost · 3 bookmarks"
    assert "fly.pieter.com" in _make_headline(text)

    # Legacy cache reformatter
    class DummyStore:
        def __init__(self):
            self.data = {
                "x_feed_cache_json": json.dumps({
                    "items": [{
                        "id": "x-post-1",
                        "content_html": (
                            "<p><em>Your X circle · 14 likes · 1 reposts · 3 bookmarks</em></p>"
                            "<p>Finally got @buk57 @ https://fly.pieter.com 😂 "
                            "https://x.com/levelsio/status/2136891322493776084/video/1 "
                            "https://twitter.com/levelsio/status/2136856156303917226</p>"
                            "<ul><li><a href=\"https://fly.pieter.com\">https://fly.pieter.com</a></li></ul>"
                            "<p><a href=\"https://x.com/levelsio/status/2136891322493776084\">View on X</a></p>"
                        ),
                        "description": "14 likes · 1 reposts · 3 bookmarks",
                    }]
                })
            }
        def get_meta(self, k, default=""):
            return self.data.get(k, default)
        def set_meta(self, k, v):
            self.data[k] = v

    ds = DummyStore()
    changed = reformat_cached_x_items(ds)
    assert changed == 1
    out_item = json.loads(ds.data["x_feed_cache_json"])["items"][0]
    out_html = out_item["content_html"]
    assert "/video/1" not in out_html
    assert "1 reposts" not in out_html
    assert "1 repost" in out_html
    assert "View on X" not in out_html
    assert "Quoted @levelsio" in out_html
    assert "<ul>" not in out_html


def test_sponsor_ad_filter_precision():
    from app.sync_worker import is_sponsored_ad

    assert is_sponsored_ad("(Sponsor) Obscura VPN", "https://sixcolors.com/sponsor/2026/12/obscura-vpn-2/")
    assert is_sponsored_ad("(Sponsor) Obscura VPN: What if Private Relay worked for every app?", "https://sixcolors.com/feed-only/2026/12/obscura-vpn/")
    assert is_sponsored_ad("[Sponsor] WorkOS: Give AI Agents Their Own Identity", "https://www.agentauth.com/")
    assert is_sponsored_ad("[Sponsor] Queue: Your New Contacts App", "https://queue.community/?ref=df-post")
    assert is_sponsored_ad("Sponsored: Better Mac Backups", "https://example.com/post")
    assert is_sponsored_ad("Regular Title", "https://example.com/paid-post/foo")
    assert is_sponsored_ad("Obscura", "https://example.com/p", "My thanks to Obscura for sponsoring this week.")

    assert not is_sponsored_ad("Apple ends sponsor deal with Formula 1", "https://theverge.com/2026/12/apple-f1")
    assert not is_sponsored_ad("How podcast sponsors work", "https://example.com/article", "Long reporting. " * 100)
    assert not is_sponsored_ad("My favorite iPhone Duo accessories", "https://sixcolors.com/post/2026/12/iphone-duo/")
    assert not is_sponsored_ad(
        "(Podcast) The Rebound 630: Get Your Kvetch In",
        "https://sixcolors.com/podcast/2026/12/the-rebound-630-get-your-kvetch-in/",
        "This Week's Sponsor Obscura VPN. We discuss 27.3 updates.",
    )


def test_x_feed_uses_full_note_tweet_and_unescapes():
    from app.x_feed import extract_tweet_parts, _reformat_legacy_item_html

    tweet = {
        "id": "999",
        "text": "Truncated preview...",
        "note_tweet": {
            "text": "&gt; quoted line &amp; more\n\nFull ending sentence https://t.co/full",
            "entities": {
                "urls": [{"url": "https://t.co/full", "expanded_url": "https://example.com/full"}]
            },
        },
        "entities": {},
    }
    text, ext_links, _ = extract_tweet_parts(tweet)
    assert text.startswith("> quoted line & more")
    assert "Full ending sentence" in text
    assert "Truncated preview" not in text
    assert ext_links == ["https://example.com/full"]

    legacy = "<p>&amp;gt; double escaped &amp;amp; test</p>"
    fixed = _reformat_legacy_item_html(legacy)
    assert "&amp;gt;" not in fixed
    assert "&amp;amp;" not in fixed
    assert "&gt; double escaped &amp; test" in fixed
