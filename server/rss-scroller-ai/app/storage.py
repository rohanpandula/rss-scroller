from __future__ import annotations

import json
import sqlite3
import threading
import time
from typing import Any

import numpy as np


def _now_iso() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def vec_to_blob(vec: np.ndarray) -> bytes:
    arr = np.asarray(vec, dtype=np.float32)
    return arr.tobytes()


def blob_to_vec(blob: bytes | None) -> np.ndarray | None:
    if not blob:
        return None
    return np.frombuffer(blob, dtype=np.float32).copy()


class IntelligenceStore:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        self._lock = threading.RLock()
        self._conn = sqlite3.connect(db_path, check_same_thread=False)
        self._conn.row_factory = sqlite3.Row
        with self._lock:
            self._conn.execute("PRAGMA journal_mode=WAL;")
            self._conn.execute("PRAGMA synchronous=NORMAL;")
            self._conn.execute("PRAGMA foreign_keys=ON;")
            self._init_schema()

    def _init_schema(self) -> None:
        self._conn.executescript(
            """
            CREATE TABLE IF NOT EXISTS articles (
                id INTEGER PRIMARY KEY,
                source_provider TEXT NOT NULL DEFAULT 'miniflux',
                feed_id INTEGER NOT NULL,
                feed_title TEXT NOT NULL DEFAULT '',
                category_title TEXT NOT NULL DEFAULT '',
                title TEXT NOT NULL,
                url TEXT NOT NULL,
                author TEXT NOT NULL DEFAULT '',
                content_html TEXT NOT NULL DEFAULT '',
                plain_text TEXT NOT NULL DEFAULT '',
                published_at TEXT NOT NULL,
                status TEXT NOT NULL DEFAULT 'unread',
                starred INTEGER NOT NULL DEFAULT 0,
                reading_time INTEGER NOT NULL DEFAULT 1,
                hero_image_url TEXT NOT NULL DEFAULT '',
                is_youtube INTEGER NOT NULL DEFAULT 0,
                youtube_video_id TEXT NOT NULL DEFAULT '',
                updated_at TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_articles_pub ON articles(published_at DESC);
            CREATE INDEX IF NOT EXISTS idx_articles_status ON articles(status);
            CREATE INDEX IF NOT EXISTS idx_articles_feed ON articles(feed_id);

            CREATE TABLE IF NOT EXISTS embeddings (
                article_id INTEGER PRIMARY KEY,
                dim INTEGER NOT NULL,
                vec BLOB NOT NULL,
                model TEXT NOT NULL DEFAULT '',
                updated_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS clusters (
                cluster_id TEXT PRIMARY KEY,
                primary_article_id INTEGER NOT NULL,
                member_ids_json TEXT NOT NULL,
                divergence_note TEXT NOT NULL DEFAULT '',
                cluster_reason TEXT NOT NULL DEFAULT '',
                divergence_key TEXT NOT NULL DEFAULT '',
                updated_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS cluster_constraints (
                article_a INTEGER NOT NULL,
                article_b INTEGER NOT NULL,
                kind TEXT NOT NULL CHECK(kind IN ('cannot_link', 'must_link')),
                created_at TEXT NOT NULL,
                PRIMARY KEY (article_a, article_b)
            );

            CREATE TABLE IF NOT EXISTS feedback_events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                article_id INTEGER NOT NULL,
                feed_id INTEGER NOT NULL DEFAULT 0,
                event_type TEXT NOT NULL,
                value REAL NOT NULL DEFAULT 1.0,
                created_at REAL NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_feedback_article ON feedback_events(article_id);
            CREATE INDEX IF NOT EXISTS idx_feedback_feed ON feedback_events(feed_id);

            CREATE TABLE IF NOT EXISTS triage_scores (
                article_id INTEGER PRIMARY KEY,
                bucket TEXT NOT NULL CHECK(bucket IN ('must_read', 'skim', 'skip')),
                score REAL NOT NULL,
                reason TEXT NOT NULL,
                user_override INTEGER NOT NULL DEFAULT 0,
                updated_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS followed_stories (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                title TEXT NOT NULL,
                seed_article_id INTEGER,
                baseline_facts_json TEXT NOT NULL DEFAULT '[]',
                entities_json TEXT NOT NULL DEFAULT '[]',
                embedding BLOB,
                track_web INTEGER NOT NULL DEFAULT 1,
                muted INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL,
                last_checked_at TEXT
            );

            CREATE TABLE IF NOT EXISTS story_updates (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                story_id INTEGER NOT NULL,
                article_id INTEGER,
                article_title TEXT NOT NULL,
                article_url TEXT NOT NULL,
                source_title TEXT NOT NULL,
                summary_one_line TEXT NOT NULL,
                is_read INTEGER NOT NULL DEFAULT 0,
                feedback TEXT NOT NULL DEFAULT '',
                created_at TEXT NOT NULL,
                UNIQUE(story_id, article_url)
            );

            CREATE TABLE IF NOT EXISTS youtube_cache (
                video_id TEXT PRIMARY KEY,
                channel_title TEXT NOT NULL DEFAULT '',
                duration_seconds INTEGER NOT NULL DEFAULT 0,
                summary TEXT NOT NULL DEFAULT '',
                transcript_json TEXT NOT NULL DEFAULT '[]',
                is_short INTEGER NOT NULL DEFAULT 0,
                updated_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS watch_queries (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                query_text TEXT NOT NULL,
                sensitivity TEXT NOT NULL DEFAULT 'balanced' CHECK(sensitivity IN ('strict', 'balanced', 'broad')),
                include_web INTEGER NOT NULL DEFAULT 0,
                muted INTEGER NOT NULL DEFAULT 0,
                embedding BLOB,
                threshold_offset REAL NOT NULL DEFAULT 0.0,
                negative_examples_json TEXT NOT NULL DEFAULT '[]',
                created_at TEXT NOT NULL,
                last_checked_at TEXT
            );

            CREATE TABLE IF NOT EXISTS watch_hits (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                query_id INTEGER NOT NULL,
                article_id INTEGER,
                article_title TEXT NOT NULL,
                article_url TEXT NOT NULL,
                source_title TEXT NOT NULL,
                reason_one_line TEXT NOT NULL,
                confidence REAL NOT NULL DEFAULT 0.0,
                is_read INTEGER NOT NULL DEFAULT 0,
                feedback TEXT NOT NULL DEFAULT '',
                created_at TEXT NOT NULL,
                UNIQUE(query_id, article_url)
            );

            CREATE TABLE IF NOT EXISTS meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS pairing_codes (
                code_hash TEXT PRIMARY KEY,
                expires_at REAL NOT NULL,
                created_at TEXT NOT NULL
            );
            """
        )
        # Non-destructive column migrations for existing databases
        for ddl in (
            "ALTER TABLE youtube_cache ADD COLUMN is_short INTEGER NOT NULL DEFAULT 0",
            "ALTER TABLE articles ADD COLUMN full_text_fetched INTEGER NOT NULL DEFAULT 0",
            "ALTER TABLE articles ADD COLUMN hero_checked INTEGER NOT NULL DEFAULT 0",
        ):
            try:
                self._conn.execute(ddl)
            except sqlite3.OperationalError:
                pass
        self._conn.commit()

    def set_meta(self, key: str, value: str) -> None:
        with self._lock:
            self._conn.execute(
                "INSERT INTO meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                (key, value),
            )
            self._conn.commit()

    def get_meta(self, key: str, default: str = "") -> str:
        with self._lock:
            row = self._conn.execute("SELECT value FROM meta WHERE key=?", (key,)).fetchone()
            return str(row["value"]) if row else default

    def upsert_articles(self, items: list[dict[str, Any]]) -> list[int]:
        if not items:
            return []
        now = _now_iso()
        changed_ids: list[int] = []
        with self._lock:
            for item in items:
                aid = int(item["id"])
                existing = self._conn.execute(
                    "SELECT title, url, plain_text, reading_time, full_text_fetched FROM articles WHERE id=?", (aid,)
                ).fetchone()
                same_url = existing is not None and existing["url"] == item.get("url", "")
                text = item.get("plain_text", "")
                minutes = int(item.get("reading_time", 1))
                if same_url and existing["full_text_fetched"] and len(existing["plain_text"]) > len(text):
                    text, minutes = existing["plain_text"], existing["reading_time"]
                self._conn.execute(
                    """
                    INSERT INTO articles (
                        id, source_provider, feed_id, feed_title, category_title, title, url, author,
                        content_html, plain_text, published_at, status, starred, reading_time,
                        hero_image_url, is_youtube, youtube_video_id, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        source_provider=excluded.source_provider,
                        feed_id=excluded.feed_id,
                        feed_title=excluded.feed_title,
                        category_title=excluded.category_title,
                        title=excluded.title,
                        url=excluded.url,
                        author=excluded.author,
                        content_html=excluded.content_html,
                        plain_text=excluded.plain_text,
                        published_at=excluded.published_at,
                        status=excluded.status,
                        starred=excluded.starred,
                        reading_time=excluded.reading_time,
                        full_text_fetched=CASE WHEN articles.url=excluded.url THEN articles.full_text_fetched ELSE 0 END,
                        hero_checked=CASE WHEN articles.url=excluded.url THEN articles.hero_checked ELSE 0 END,
                        hero_image_url=CASE WHEN articles.url!=excluded.url OR excluded.hero_image_url != ''
                            THEN excluded.hero_image_url ELSE articles.hero_image_url END,
                        is_youtube=excluded.is_youtube,
                        youtube_video_id=excluded.youtube_video_id,
                        updated_at=excluded.updated_at
                    """,
                    (
                        aid,
                        item.get("source_provider", "miniflux"),
                        int(item.get("feed_id", 0)),
                        item.get("feed_title", ""),
                        item.get("category_title", ""),
                        item.get("title", ""),
                        item.get("url", ""),
                        item.get("author", ""),
                        item.get("content_html", ""),
                        text,
                        item.get("published_at", now),
                        item.get("status", "unread"),
                        1 if item.get("starred") else 0,
                        minutes,
                        item.get("hero_image_url", ""),
                        1 if item.get("is_youtube") else 0,
                        item.get("youtube_video_id", ""),
                        now,
                    ),
                )
                if not same_url or existing["title"] != item.get("title", "") or existing["plain_text"] != text:
                    self._conn.execute("DELETE FROM embeddings WHERE article_id=?", (aid,))
                    changed_ids.append(aid)
            self._conn.commit()
        return changed_ids

    def get_articles(
        self,
        *,
        status: str | None = None,
        limit: int = 400,
        feed_id: int | None = None,
    ) -> list[dict[str, Any]]:
        clauses = []
        params: list[Any] = []
        if status:
            clauses.append("status=?")
            params.append(status)
        if feed_id is not None:
            clauses.append("feed_id=?")
            params.append(feed_id)
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        sql = f"SELECT * FROM articles {where} ORDER BY published_at DESC LIMIT ?"
        params.append(limit)
        with self._lock:
            rows = self._conn.execute(sql, params).fetchall()
            return [dict(r) for r in rows]

    def get_article(self, article_id: int) -> dict[str, Any] | None:
        with self._lock:
            row = self._conn.execute("SELECT * FROM articles WHERE id=?", (article_id,)).fetchone()
            return dict(row) if row else None

    def get_articles_needing_hero_image(self, limit: int = 40) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT id, url FROM articles
                WHERE hero_image_url = '' AND hero_checked = 0 AND is_youtube = 0
                ORDER BY published_at DESC
                LIMIT ?
                """,
                (limit,),
            ).fetchall()
            return [dict(r) for r in rows]

    def update_article_hero_image(self, article_id: int, hero_url: str) -> bool:
        with self._lock:
            if hero_url:
                self._conn.execute(
                    "UPDATE articles SET hero_image_url=?, hero_checked=1 WHERE id=?",
                    (hero_url, int(article_id)),
                )
            else:
                self._conn.execute(
                    "UPDATE articles SET hero_checked=1 WHERE id=?",
                    (int(article_id),),
                )
            self._conn.commit()
        return bool(hero_url)

    def get_hero_images(self, limit: int = 500) -> dict[str, str]:
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT id, hero_image_url FROM articles
                WHERE hero_image_url != ''
                ORDER BY published_at DESC
                LIMIT ?
                """,
                (limit,),
            ).fetchall()
            return {str(r["id"]): str(r["hero_image_url"]) for r in rows}

    def get_articles_missing_embeddings(self, limit: int = 200, model: str | None = None) -> list[dict[str, Any]]:
        with self._lock:
            if model:
                rows = self._conn.execute(
                    """
                    SELECT a.* FROM articles a
                    LEFT JOIN embeddings e ON e.article_id = a.id
                    WHERE e.article_id IS NULL OR e.model != ?
                    ORDER BY a.published_at DESC
                    LIMIT ?
                    """,
                    (model, limit),
                ).fetchall()
            else:
                rows = self._conn.execute(
                    """
                    SELECT a.* FROM articles a
                    LEFT JOIN embeddings e ON e.article_id = a.id
                    WHERE e.article_id IS NULL
                    ORDER BY a.published_at DESC
                    LIMIT ?
                    """,
                    (limit,),
                ).fetchall()
            return [dict(r) for r in rows]

    def save_embeddings(self, pairs: list[tuple[int, np.ndarray, str]]) -> None:
        if not pairs:
            return
        now = _now_iso()
        with self._lock:
            self._conn.executemany(
                """
                INSERT INTO embeddings(article_id, dim, vec, model, updated_at)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(article_id) DO UPDATE SET
                    dim=excluded.dim, vec=excluded.vec, model=excluded.model, updated_at=excluded.updated_at
                """,
                [(int(aid), int(len(vec)), vec_to_blob(vec), model, now) for aid, vec, model in pairs],
            )
            self._conn.commit()

    def load_embeddings(self, article_ids: list[int] | None = None) -> dict[int, np.ndarray]:
        with self._lock:
            if article_ids is None:
                rows = self._conn.execute("SELECT article_id, vec FROM embeddings").fetchall()
            elif not article_ids:
                return {}
            else:
                placeholders = ",".join("?" for _ in article_ids)
                rows = self._conn.execute(
                    f"SELECT article_id, vec FROM embeddings WHERE article_id IN ({placeholders})",
                    article_ids,
                ).fetchall()
            out: dict[int, np.ndarray] = {}
            for row in rows:
                v = blob_to_vec(row["vec"])
                if v is not None:
                    out[int(row["article_id"])] = v
            return out

    # Clusters
    def get_constraints(self) -> tuple[set[tuple[int, int]], set[tuple[int, int]]]:
        with self._lock:
            rows = self._conn.execute("SELECT article_a, article_b, kind FROM cluster_constraints").fetchall()
        cannot_link: set[tuple[int, int]] = set()
        must_link: set[tuple[int, int]] = set()
        for r in rows:
            pair = (min(int(r["article_a"]), int(r["article_b"])), max(int(r["article_a"]), int(r["article_b"])))
            if r["kind"] == "cannot_link":
                cannot_link.add(pair)
            else:
                must_link.add(pair)
        return cannot_link, must_link

    def add_cluster_constraint(self, a: int, b: int, kind: str) -> None:
        lo, hi = min(int(a), int(b)), max(int(a), int(b))
        if lo == hi:
            return
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO cluster_constraints(article_a, article_b, kind, created_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(article_a, article_b) DO UPDATE SET kind=excluded.kind, created_at=excluded.created_at
                """,
                (lo, hi, kind, _now_iso()),
            )
            self._conn.commit()

    def get_existing_divergence_cache(self) -> dict[str, str]:
        with self._lock:
            rows = self._conn.execute("SELECT divergence_key, divergence_note FROM clusters WHERE divergence_key != ''").fetchall()
            return {str(r["divergence_key"]): str(r["divergence_note"]) for r in rows}

    def replace_clusters(self, clusters: list[dict[str, Any]]) -> None:
        now = _now_iso()
        with self._lock:
            self._conn.execute("DELETE FROM clusters")
            self._conn.executemany(
                """
                INSERT INTO clusters(cluster_id, primary_article_id, member_ids_json, divergence_note, cluster_reason, divergence_key, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                [
                    (
                        c["cluster_id"],
                        int(c["primary_article_id"]),
                        json.dumps([int(x) for x in c["member_ids"]]),
                        c.get("divergence_note", ""),
                        c.get("cluster_reason", ""),
                        c.get("divergence_key", ""),
                        now,
                    )
                    for c in clusters
                ],
            )
            self._conn.commit()

    def get_clusters(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute("SELECT * FROM clusters ORDER BY updated_at DESC").fetchall()
        out = []
        for r in rows:
            out.append(
                {
                    "cluster_id": str(r["cluster_id"]),
                    "primary_article_id": int(r["primary_article_id"]),
                    "member_ids": [int(x) for x in json.loads(r["member_ids_json"])],
                    "divergence_note": str(r["divergence_note"]),
                    "reason": str(r["cluster_reason"]),
                }
            )
        return out

    # Feedback & Triage
    def add_feedback(self, article_id: int, feed_id: int, event_type: str, value: float = 1.0) -> None:
        with self._lock:
            self._conn.execute(
                "INSERT INTO feedback_events(article_id, feed_id, event_type, value, created_at) VALUES (?, ?, ?, ?, ?)",
                (int(article_id), int(feed_id), event_type, float(value), time.time()),
            )
            self._conn.commit()

    def get_feedback_events(self, limit: int = 2000) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                "SELECT * FROM feedback_events ORDER BY created_at DESC LIMIT ?", (limit,)
            ).fetchall()
            return [dict(r) for r in rows]

    def get_triage_overrides(self) -> dict[int, str]:
        with self._lock:
            rows = self._conn.execute(
                "SELECT article_id, bucket FROM triage_scores WHERE user_override=1"
            ).fetchall()
            return {int(r["article_id"]): str(r["bucket"]) for r in rows}

    def save_triage_scores(self, scores: list[dict[str, Any]]) -> None:
        if not scores:
            return
        now = _now_iso()
        with self._lock:
            self._conn.executemany(
                """
                INSERT INTO triage_scores(article_id, bucket, score, reason, user_override, updated_at)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(article_id) DO UPDATE SET
                    bucket=excluded.bucket,
                    score=excluded.score,
                    reason=excluded.reason,
                    user_override=excluded.user_override,
                    updated_at=excluded.updated_at
                """,
                [
                    (
                        int(s["article_id"]),
                        s["bucket"],
                        float(s["score"]),
                        s["reason"],
                        1 if s.get("user_override") else 0,
                        now,
                    )
                    for s in scores
                ],
            )
            self._conn.commit()

    def get_triage_scores(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute("SELECT * FROM triage_scores ORDER BY score DESC").fetchall()
            return [
                {
                    "article_id": int(r["article_id"]),
                    "bucket": str(r["bucket"]),
                    "score": round(float(r["score"]), 1),
                    "reason": str(r["reason"]),
                    "user_override": bool(r["user_override"]),
                }
                for r in rows
            ]

    # Followed stories
    def create_followed_story(
        self,
        title: str,
        seed_article_id: int | None,
        baseline_facts: list[str],
        entities: list[str],
        embedding: np.ndarray,
        track_web: bool = True,
    ) -> dict[str, Any]:
        now = _now_iso()
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO followed_stories(title, seed_article_id, baseline_facts_json, entities_json, embedding, track_web, muted, created_at)
                VALUES (?, ?, ?, ?, ?, ?, 0, ?)
                """,
                (
                    title,
                    seed_article_id,
                    json.dumps(baseline_facts),
                    json.dumps(entities),
                    vec_to_blob(embedding),
                    1 if track_web else 0,
                    now,
                ),
            )
            story_id = int(cur.lastrowid)
            self._conn.commit()
        return self.get_followed_story(story_id) or {}

    def get_followed_story(self, story_id: int) -> dict[str, Any] | None:
        with self._lock:
            r = self._conn.execute("SELECT * FROM followed_stories WHERE id=?", (story_id,)).fetchone()
        return self._row_to_story(r) if r else None

    def get_followed_stories(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute("SELECT * FROM followed_stories ORDER BY created_at DESC").fetchall()
        return [self._row_to_story(r) for r in rows]

    def _row_to_story(self, r: sqlite3.Row) -> dict[str, Any]:
        return {
            "id": int(r["id"]),
            "title": str(r["title"]),
            "seed_article_id": int(r["seed_article_id"]) if r["seed_article_id"] is not None else None,
            "baseline_facts": json.loads(r["baseline_facts_json"] or "[]"),
            "entities": json.loads(r["entities_json"] or "[]"),
            "track_web": bool(r["track_web"]),
            "muted": bool(r["muted"]),
            "created_at": str(r["created_at"]),
            "last_checked_at": r["last_checked_at"],
            "_embedding": blob_to_vec(r["embedding"]),
        }

    def delete_followed_story(self, story_id: int) -> None:
        with self._lock:
            self._conn.execute("DELETE FROM story_updates WHERE story_id=?", (story_id,))
            self._conn.execute("DELETE FROM followed_stories WHERE id=?", (story_id,))
            self._conn.commit()

    def update_followed_story(self, story_id: int, *, muted: bool | None = None, track_web: bool | None = None, baseline_facts: list[str] | None = None, checked: bool = False) -> None:
        with self._lock:
            if muted is not None:
                self._conn.execute("UPDATE followed_stories SET muted=? WHERE id=?", (1 if muted else 0, story_id))
            if track_web is not None:
                self._conn.execute("UPDATE followed_stories SET track_web=? WHERE id=?", (1 if track_web else 0, story_id))
            if baseline_facts is not None:
                self._conn.execute("UPDATE followed_stories SET baseline_facts_json=? WHERE id=?", (json.dumps(baseline_facts), story_id))
            if checked:
                self._conn.execute("UPDATE followed_stories SET last_checked_at=? WHERE id=?", (_now_iso(), story_id))
            self._conn.commit()

    def insert_story_update(
        self,
        story_id: int,
        article_id: int | None,
        article_title: str,
        article_url: str,
        source_title: str,
        summary_one_line: str,
    ) -> dict[str, Any] | None:
        now = _now_iso()
        with self._lock:
            try:
                cur = self._conn.execute(
                    """
                    INSERT INTO story_updates(story_id, article_id, article_title, article_url, source_title, summary_one_line, is_read, feedback, created_at)
                    VALUES (?, ?, ?, ?, ?, ?, 0, '', ?)
                    """,
                    (story_id, article_id, article_title, article_url, source_title, summary_one_line, now),
                )
                self._conn.commit()
                uid = int(cur.lastrowid)
                return {
                    "id": uid,
                    "story_id": story_id,
                    "article_id": article_id,
                    "article_title": article_title,
                    "article_url": article_url,
                    "source_title": source_title,
                    "summary_one_line": summary_one_line,
                    "is_read": False,
                    "feedback": "",
                    "created_at": now,
                }
            except sqlite3.IntegrityError:
                return None

    def get_story_updates(self, story_id: int | None = None, include_rejected: bool = False) -> list[dict[str, Any]]:
        clauses = []
        params: list[Any] = []
        if story_id is not None:
            clauses.append("story_id=?")
            params.append(story_id)
        if not include_rejected:
            clauses.append("feedback != 'not_material'")
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        with self._lock:
            rows = self._conn.execute(f"SELECT * FROM story_updates {where} ORDER BY created_at DESC", params).fetchall()
        return [
            {
                "id": int(r["id"]),
                "story_id": int(r["story_id"]),
                "article_id": int(r["article_id"]) if r["article_id"] is not None else None,
                "article_title": str(r["article_title"]),
                "article_url": str(r["article_url"]),
                "source_title": str(r["source_title"]),
                "summary_one_line": str(r["summary_one_line"]),
                "is_read": bool(r["is_read"]),
                "feedback": str(r["feedback"]),
                "created_at": str(r["created_at"]),
            }
            for r in rows
        ]

    def set_story_update_feedback(self, update_id: int, feedback: str) -> None:
        with self._lock:
            self._conn.execute(
                "UPDATE story_updates SET feedback=?, is_read=1 WHERE id=?",
                (feedback, update_id),
            )
            self._conn.commit()

    # Full-text extraction queue & preference sync
    def get_articles_needing_full_text(self, limit: int = 12, min_chars: int = 450) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute(
                """
                SELECT * FROM articles
                WHERE is_youtube = 0
                  AND COALESCE(full_text_fetched, 0) = 0
                  AND LENGTH(plain_text) < ?
                  AND url LIKE 'http%'
                ORDER BY published_at DESC
                LIMIT ?
                """,
                (min_chars, limit),
            ).fetchall()
            return [dict(r) for r in rows]

    def update_article_full_text(self, article_id: int, plain_text: str) -> bool:
        now = _now_iso()
        with self._lock:
            row = self._conn.execute("SELECT plain_text FROM articles WHERE id=?", (article_id,)).fetchone()
            if not row:
                return False
            old_len = len(str(row["plain_text"] or ""))
            if plain_text and len(plain_text) > old_len + 120:
                words = max(1, len(plain_text.split()))
                est_min = max(1, round(words / 220))
                self._conn.execute(
                    "UPDATE articles SET plain_text=?, reading_time=?, full_text_fetched=1, updated_at=? WHERE id=?",
                    (plain_text, est_min, now, article_id),
                )
                # Force re-embedding with the fuller content on next pass
                self._conn.execute("DELETE FROM embeddings WHERE article_id=?", (article_id,))
                self._conn.commit()
                return True
            self._conn.execute("UPDATE articles SET full_text_fetched=1, updated_at=? WHERE id=?", (now, article_id))
            self._conn.commit()
            return False

    def get_preferences(self) -> dict[str, Any] | None:
        raw = self.get_meta("reader_preferences_json", "")
        if not raw:
            return None
        try:
            data = json.loads(raw)
            return data if isinstance(data, dict) else None
        except Exception:
            return None

    def save_preferences(self, data: dict[str, Any]) -> None:
        self.set_meta("reader_preferences_json", json.dumps(data))

    # YouTube Cache
    def get_youtube_cache(self, video_id: str) -> dict[str, Any] | None:
        with self._lock:
            r = self._conn.execute("SELECT * FROM youtube_cache WHERE video_id=?", (video_id,)).fetchone()
        if not r:
            return None
        is_short = bool(r["is_short"]) if "is_short" in r.keys() else False
        return {
            "video_id": str(r["video_id"]),
            "channel_title": str(r["channel_title"]),
            "duration_seconds": int(r["duration_seconds"]),
            "summary": str(r["summary"]),
            "transcript_segments": json.loads(r["transcript_json"] or "[]"),
            "is_short": is_short,
            "updated_at": str(r["updated_at"]),
        }

    def get_all_youtube_summaries(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute("SELECT video_id, channel_title, duration_seconds, summary, is_short, updated_at FROM youtube_cache").fetchall()
        return [
            {
                "video_id": str(r["video_id"]),
                "channel_title": str(r["channel_title"]),
                "duration_seconds": int(r["duration_seconds"]),
                "summary": str(r["summary"]),
                "transcript_segments": [],
                "is_short": bool(r["is_short"]),
                "updated_at": str(r["updated_at"]),
            }
            for r in rows
        ]

    def save_youtube_cache(
        self,
        video_id: str,
        channel_title: str,
        duration_seconds: int,
        summary: str,
        transcript_segments: list[dict[str, Any]],
        is_short: bool = False,
    ) -> None:
        with self._lock:
            self._conn.execute(
                """
                INSERT INTO youtube_cache(video_id, channel_title, duration_seconds, summary, transcript_json, is_short, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(video_id) DO UPDATE SET
                    channel_title=excluded.channel_title,
                    duration_seconds=excluded.duration_seconds,
                    summary=excluded.summary,
                    transcript_json=excluded.transcript_json,
                    is_short=excluded.is_short,
                    updated_at=excluded.updated_at
                """,
                (video_id, channel_title, int(duration_seconds), summary, json.dumps(transcript_segments), 1 if is_short else 0, _now_iso()),
            )
            self._conn.commit()

    # Watch Queries & Hits
    def create_watch_query(
        self,
        query_text: str,
        sensitivity: str,
        include_web: bool,
        embedding: np.ndarray,
    ) -> dict[str, Any]:
        now = _now_iso()
        with self._lock:
            cur = self._conn.execute(
                """
                INSERT INTO watch_queries(query_text, sensitivity, include_web, muted, embedding, threshold_offset, negative_examples_json, created_at)
                VALUES (?, ?, ?, 0, ?, 0.0, '[]', ?)
                """,
                (query_text, sensitivity, 1 if include_web else 0, vec_to_blob(embedding), now),
            )
            qid = int(cur.lastrowid)
            self._conn.commit()
        return self.get_watch_query(qid) or {}

    def get_watch_query(self, query_id: int) -> dict[str, Any] | None:
        with self._lock:
            r = self._conn.execute("SELECT * FROM watch_queries WHERE id=?", (query_id,)).fetchone()
        return self._row_to_query(r) if r else None

    def get_watch_queries(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = self._conn.execute("SELECT * FROM watch_queries ORDER BY created_at DESC").fetchall()
        return [self._row_to_query(r) for r in rows]

    def _row_to_query(self, r: sqlite3.Row) -> dict[str, Any]:
        return {
            "id": int(r["id"]),
            "query_text": str(r["query_text"]),
            "sensitivity": str(r["sensitivity"]),
            "include_web": bool(r["include_web"]),
            "muted": bool(r["muted"]),
            "threshold_offset": float(r["threshold_offset"]),
            "negative_examples": json.loads(r["negative_examples_json"] or "[]"),
            "created_at": str(r["created_at"]),
            "last_checked_at": r["last_checked_at"],
            "_embedding": blob_to_vec(r["embedding"]),
        }

    def update_watch_query(
        self,
        query_id: int,
        *,
        sensitivity: str | None = None,
        include_web: bool | None = None,
        muted: bool | None = None,
        threshold_offset: float | None = None,
        negative_examples: list[str] | None = None,
        checked: bool = False,
    ) -> dict[str, Any] | None:
        with self._lock:
            if sensitivity is not None:
                self._conn.execute("UPDATE watch_queries SET sensitivity=? WHERE id=?", (sensitivity, query_id))
            if include_web is not None:
                self._conn.execute("UPDATE watch_queries SET include_web=? WHERE id=?", (1 if include_web else 0, query_id))
            if muted is not None:
                self._conn.execute("UPDATE watch_queries SET muted=? WHERE id=?", (1 if muted else 0, query_id))
            if threshold_offset is not None:
                self._conn.execute("UPDATE watch_queries SET threshold_offset=? WHERE id=?", (max(-0.12, min(0.18, threshold_offset)), query_id))
            if negative_examples is not None:
                self._conn.execute("UPDATE watch_queries SET negative_examples_json=? WHERE id=?", (json.dumps(negative_examples[-20:]), query_id))
            if checked:
                self._conn.execute("UPDATE watch_queries SET last_checked_at=? WHERE id=?", (_now_iso(), query_id))
            self._conn.commit()
        return self.get_watch_query(query_id)

    def delete_watch_query(self, query_id: int) -> None:
        with self._lock:
            self._conn.execute("DELETE FROM watch_hits WHERE query_id=?", (query_id,))
            self._conn.execute("DELETE FROM watch_queries WHERE id=?", (query_id,))
            self._conn.commit()

    def insert_watch_hit(
        self,
        query_id: int,
        article_id: int | None,
        article_title: str,
        article_url: str,
        source_title: str,
        reason_one_line: str,
        confidence: float,
    ) -> dict[str, Any] | None:
        now = _now_iso()
        with self._lock:
            try:
                cur = self._conn.execute(
                    """
                    INSERT INTO watch_hits(query_id, article_id, article_title, article_url, source_title, reason_one_line, confidence, is_read, feedback, created_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, 0, '', ?)
                    """,
                    (query_id, article_id, article_title, article_url, source_title, reason_one_line, float(confidence), now),
                )
                self._conn.commit()
                return {
                    "id": int(cur.lastrowid),
                    "query_id": query_id,
                    "article_id": article_id,
                    "article_title": article_title,
                    "article_url": article_url,
                    "source_title": source_title,
                    "reason_one_line": reason_one_line,
                    "confidence": float(confidence),
                    "is_read": False,
                    "feedback": "",
                    "created_at": now,
                }
            except sqlite3.IntegrityError:
                return None

    def get_watch_hits(self, query_id: int | None = None, include_rejected: bool = False) -> list[dict[str, Any]]:
        clauses = []
        params: list[Any] = []
        if query_id is not None:
            clauses.append("query_id=?")
            params.append(query_id)
        if not include_rejected:
            clauses.append("feedback != 'not_a_match'")
        where = f"WHERE {' AND '.join(clauses)}" if clauses else ""
        with self._lock:
            rows = self._conn.execute(f"SELECT * FROM watch_hits {where} ORDER BY created_at DESC", params).fetchall()
        return [
            {
                "id": int(r["id"]),
                "query_id": int(r["query_id"]),
                "article_id": int(r["article_id"]) if r["article_id"] is not None else None,
                "article_title": str(r["article_title"]),
                "article_url": str(r["article_url"]),
                "source_title": str(r["source_title"]),
                "reason_one_line": str(r["reason_one_line"]),
                "confidence": round(float(r["confidence"]), 2),
                "is_read": bool(r["is_read"]),
                "feedback": str(r["feedback"]),
                "created_at": str(r["created_at"]),
            }
            for r in rows
        ]

    def get_watch_hit(self, hit_id: int) -> dict[str, Any] | None:
        with self._lock:
            r = self._conn.execute("SELECT * FROM watch_hits WHERE id=?", (hit_id,)).fetchone()
        return dict(r) if r else None

    def set_watch_hit_feedback(self, hit_id: int, feedback: str) -> None:
        with self._lock:
            self._conn.execute("UPDATE watch_hits SET feedback=?, is_read=1 WHERE id=?", (feedback, hit_id))
            self._conn.commit()

    def create_pairing_code(self, code_hash: str, ttl_seconds: int) -> float:
        now = time.time()
        expires_at = now + float(ttl_seconds)
        created_at = _now_iso()
        with self._lock:
            self._conn.execute("DELETE FROM pairing_codes WHERE expires_at <= ?", (now,))
            self._conn.execute(
                "INSERT INTO pairing_codes(code_hash, expires_at, created_at) VALUES(?, ?, ?)",
                (code_hash, expires_at, created_at),
            )
            self._conn.commit()
        return expires_at

    def consume_pairing_code(self, code_hash: str) -> bool:
        now = time.time()
        with self._lock:
            self._conn.execute("DELETE FROM pairing_codes WHERE expires_at <= ?", (now,))
            cur = self._conn.execute(
                "DELETE FROM pairing_codes WHERE code_hash=? AND expires_at > ?",
                (code_hash, now),
            )
            self._conn.commit()
            return cur.rowcount == 1
