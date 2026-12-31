#!/usr/bin/env python3
"""Read-only live content quality auditor & sanitized Duo E2E snapshot exporter.

Zero private IPs or secrets are stored in this script. Pass Tower SSH target via
`--ssh-host user@host` or env `RSS_AUDIT_SSH_HOST`.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from typing import Any


REMOTE_AUDIT_SCRIPT = r"""
import html as html_lib
import json, os, re, sqlite3, urllib.request, xml.etree.ElementTree as ET
from app.sync_worker import is_sponsored_ad
from app.discussions import extract_hn_id, flatten_hn_tree

conn = sqlite3.connect('/data/intelligence.db')
conn.row_factory = sqlite3.Row

report = {
    "unread_ads": [],
    "x_live_rss_issues": [],
    "x_db_warnings": [],
    "publisher_stubs": [],
    "article_count": 0,
    "unread_count": 0,
}

rows = conn.execute('''
    SELECT id, feed_id, feed_title, category_title, title, url, author,
           content_html, plain_text, published_at, status, starred,
           reading_time, hero_image_url, is_youtube, youtube_video_id
    FROM articles
    ORDER BY published_at DESC
    LIMIT 250
''').fetchall()

report["article_count"] = len(rows)
report["unread_count"] = sum(1 for r in rows if r["status"] == "unread")

for r in rows:
    title = str(r["title"] or "")
    url = str(r["url"] or "")
    plain = str(r["plain_text"] or "")
    html = str(r["content_html"] or "")
    if r["status"] == "unread" and is_sponsored_ad(title, url, plain):
        report["unread_ads"].append({"id": int(r["id"]), "feed": r["feed_title"], "title": title, "url": url})
    lower_plain = plain.lower()
    if len(plain) < 350 and ("add as a preferred source" in lower_plain or "all rights reserved." in lower_plain):
        report["publisher_stubs"].append({"id": int(r["id"]), "feed": r["feed_title"], "title": title, "url": url, "len": len(plain)})
    if ("//x.com/" in url.lower() or "//twitter.com/" in url.lower()):
        if "&amp;gt;" in html or "&amp;lt;" in html or "&amp;amp;" in html:
            report["x_db_warnings"].append({"id": int(r["id"]), "issue": "double_escaped_entity", "title": title[:80]})
        if "/video/1" in html or "/photo/1" in html:
            report["x_db_warnings"].append({"id": int(r["id"]), "issue": "raw_media_url", "title": title[:80]})
        if "https://t.co/" in html or "http://t.co/" in html:
            report["x_db_warnings"].append({"id": int(r["id"]), "issue": "unexpanded_tco_link", "title": title[:80]})

# Live /x/feed.xml check (strict gate fails on live feed regressions only)
token = os.environ.get("API_TOKEN", "")
headers = {"Authorization": f"Bearer {token}"} if token else {}
try:
    req = urllib.request.Request("http://127.0.0.1:8080/x/feed.xml", headers=headers)
    with urllib.request.urlopen(req, timeout=5) as resp:
        xml_text = resp.read().decode("utf-8", errors="replace")
    ET.fromstring(xml_text)
    if "/video/1" in xml_text:
        report["x_live_rss_issues"].append({"id": "feed", "issue": "video_slash_1"})
    if "/photo/1" in xml_text:
        report["x_live_rss_issues"].append({"id": "feed", "issue": "photo_slash_1"})
    if "View on X" in xml_text:
        report["x_live_rss_issues"].append({"id": "feed", "issue": "view_on_x_literal"})
    if "https://t.co/" in xml_text or "http://t.co/" in xml_text:
        report["x_live_rss_issues"].append({"id": "feed", "issue": "unexpanded_tco_link"})
    for pat in (r"\b1 likes\b", r"\b1 reposts\b", r"\b1 bookmarks\b"):
        if re.search(pat, xml_text):
            report["x_live_rss_issues"].append({"id": "feed", "issue": f"grammar:{pat}"})
    if re.search(r"&amp;(?:gt|lt|amp);", xml_text):
        report["x_live_rss_issues"].append({"id": "feed", "issue": "double_escaped_xml"})
except Exception as exc:
    report["x_live_rss_issues"].append({"id": "feed", "issue": f"fetch_error:{type(exc).__name__}"})

# Build representative snapshot covering every feed archetype
EXPORT = __EXPORT_FLAG__
snapshot = None
if EXPORT:
    selected = []
    seen_ids = set()
    def take_matching(pred, limit=3):
        c = 0
        for r in rows:
            aid = int(r["id"])
            if aid in seen_ids:
                continue
            if pred(r):
                selected.append(r)
                seen_ids.add(aid)
                c += 1
                if c >= limit:
                    break

    take_matching(lambda r: "hacker news" in str(r["feed_title"] or "").lower() and "ask hn" in str(r["title"] or "").lower(), limit=1)
    take_matching(lambda r: "hacker news" in str(r["feed_title"] or "").lower() and "ask hn" not in str(r["title"] or "").lower(), limit=3)
    take_matching(lambda r: "voices:" in str(r["title"] or "").lower() or "<ul" in str(r["content_html"] or "").lower() and ("//x.com/" in str(r["url"] or "").lower() or "//twitter.com/" in str(r["url"] or "").lower()), limit=1)
    take_matching(lambda r: "//x.com/" in str(r["url"] or "").lower() or "//twitter.com/" in str(r["url"] or "").lower(), limit=3)
    take_matching(lambda r: "petapixel" in str(r["feed_title"] or "").lower(), limit=2)
    take_matching(lambda r: "the verge" in str(r["feed_title"] or "").lower(), limit=2)
    take_matching(lambda r: "six colors" in str(r["feed_title"] or "").lower() and not is_sponsored_ad(r["title"], r["url"], r["plain_text"] or ""), limit=2)
    take_matching(lambda r: bool(r["is_youtube"]), limit=2)
    take_matching(lambda r: not is_sponsored_ad(r["title"], r["url"], r["plain_text"] or ""), limit=4)

    feeds_map = {}
    cats_map = {}
    entries_out = []
    unreads_map = {}
    next_cat_id = 1
    for r in selected:
        fid = int(r["feed_id"])
        ftitle = str(r["feed_title"] or "Feed")
        ctitle = str(r["category_title"] or "General")
        if ctitle not in cats_map:
            cats_map[ctitle] = {"id": next_cat_id, "title": ctitle, "hide_globally": False}
            next_cat_id += 1
        cat = cats_map[ctitle]
        if fid not in feeds_map:
            site = ""
            u = str(r["url"] or "")
            if u.startswith(("http://", "https://")):
                m = re.match(r"(https?://[^/]+)", u)
                site = m.group(1) if m else ""
            if "hacker news" in ftitle.lower():
                site = "https://news.ycombinator.com"
            elif "for you on x" in ftitle.lower():
                site = "https://x.com"
            feeds_map[fid] = {
                "id": fid,
                "category_id": cat["id"],
                "category": cat,
                "title": ftitle,
                "site_url": site,
                "feed_url": site,
                "crawler": False,
                "parsing_error_count": 0,
            }
        # Force unread in snapshot so UI tests can exercise Triage & reader transitions cleanly
        unreads_map[str(fid)] = unreads_map.get(str(fid), 0) + 1
        comments_url = ""
        hn_id = extract_hn_id(str(r["url"] or ""), str(r["content_html"] or ""))
        if hn_id:
            comments_url = f"https://news.ycombinator.com/item?id={hn_id}"
        enclosures = []
        hero = str(r["hero_image_url"] or "")
        if hero.startswith(("http://", "https://")):
            enclosures.append({"id": int(r["id"]) * 10, "url": hero, "mime_type": "image/jpeg", "size": 0})
        entries_out.append({
            "id": int(r["id"]),
            "feed_id": fid,
            "title": str(r["title"] or "Untitled"),
            "url": str(r["url"] or ""),
            "comments_url": comments_url,
            "author": str(r["author"] or ""),
            "content": str(r["content_html"] or ""),
            "published_at": str(r["published_at"] or "2026-12-26T18:00:00Z"),
            "status": "unread",
            "starred": bool(r["starred"]),
            "reading_time": max(1, int(r["reading_time"] or 1)),
            "feed": {
                "id": fid,
                "title": ftitle,
                "site_url": feeds_map[fid]["site_url"],
                "category": {"id": cat["id"], "title": ctitle, "hide_globally": False},
            },
            "enclosures": enclosures,
        })

    # Fetch live HN comments via Algolia API (read-only public API) for HN items in snapshot
    discussions_out = []
    for e in entries_out:
        hn_id = extract_hn_id(e["url"], e["comments_url"])
        if not hn_id:
            continue
        try:
            with urllib.request.urlopen(f"https://hn.algolia.com/api/v1/items/{hn_id}", timeout=8) as hr:
                payload = json.loads(hr.read().decode("utf-8", errors="replace"))
            op = str(payload.get("author") or "")
            raw_text = str(payload.get("text") or "")
            flat = flatten_hn_tree(payload.get("children") or [], op_author=op, max_comments=30, max_depth=4)
            discussions_out.append({
                "key": f"hackernews-{hn_id}",
                "thread": {
                    "kind": "hackernews",
                    "item_id": hn_id,
                    "title": str(payload.get("title") or e["title"]),
                    "article_url": str(payload.get("url") or ""),
                    "comments_url": f"https://news.ycombinator.com/item?id={hn_id}",
                    "author": op,
                    "points": int(payload.get("points") or 0),
                    "num_comments": len(flat),
                    "self_text": html_lib.unescape(re.sub(r"<[^>]+>", "\n", raw_text)).strip(),
                    "fallback_web": False,
                    "comments": flat,
                },
            })
        except Exception:
            pass

    triage_out = []
    for idx, e in enumerate(entries_out):
        score = max(15.0, 95.0 - idx * 3.5)
        bucket = "must_read" if score >= 75 else ("skim" if score >= 45 else "skip")
        triage_out.append({
            "article_id": e["id"],
            "bucket": bucket,
            "score": round(score, 1),
            "reason": "Live Tower snapshot item",
            "user_override": False,
        })

    snapshot = {
        "categories": list(cats_map.values()),
        "feeds": list(feeds_map.values()),
        "entries": entries_out,
        "counters": {"reads": {}, "unreads": unreads_map},
        "triage_scores": triage_out,
        "discussions": discussions_out,
    }

print(json.dumps({"report": report, "snapshot": snapshot}))
"""


def verify_snapshot_file(path: str) -> list[str]:
    """Run offline hygiene checks on an exported snapshot JSON."""
    with open(path, "r", encoding="utf-8") as fh:
        snap = json.load(fh)
    issues: list[str] = []
    double_entity_re = re.compile(r"&amp;(?:gt|lt|amp);")
    raw_entity_re = re.compile(r"&#x27;|&#39;|&amp;gt;|&amp;lt;|&amp;amp;")
    tco_re = re.compile(r"https?://t\.co/")
    sponsor_url_re = re.compile(r"/sponsor/|/sponsored/", re.IGNORECASE)
    for e in snap.get("entries", []):
        title = str(e.get("title") or "")
        url = str(e.get("url") or "")
        content = str(e.get("content") or "")
        if not title.strip():
            issues.append(f"empty_title:{e.get('id')}")
        if sponsor_url_re.search(url) or title.strip().lower().startswith("[sponsor]"):
            issues.append(f"snapshot_sponsor_leak:{e.get('id')}:{title[:60]}")
        if "//x.com/" in url.lower() or "//twitter.com/" in url.lower():
            if double_entity_re.search(content):
                issues.append(f"snapshot_double_escaped_entity:{e.get('id')}")
            if tco_re.search(content):
                issues.append(f"snapshot_unexpanded_tco:{e.get('id')}")
    for d in snap.get("discussions", []):
        th = d.get("thread") or {}
        st = str(th.get("self_text") or "")
        if raw_entity_re.search(st):
            issues.append(f"snapshot_discussion_raw_entity:{d.get('key')}")
    return issues


def main() -> int:
    parser = argparse.ArgumentParser(description="Audit live RSS Scroller Tower content and export Duo E2E snapshot.")
    parser.add_argument("--ssh-host", default=os.environ.get("RSS_AUDIT_SSH_HOST", ""), help="SSH target (e.g. user@host)")
    parser.add_argument("--export-snapshot", default="", help="Write sanitized snapshot JSON to this path")
    parser.add_argument("--verify-snapshot", default="", help="Run offline content hygiene checks on an existing snapshot JSON")
    parser.add_argument("--strict", action="store_true", help="Exit non-zero if unread ads, live /x/feed.xml issues, or snapshot issues are found")
    args = parser.parse_args()

    if args.verify_snapshot:
        issues = verify_snapshot_file(args.verify_snapshot)
        print(f"=== Offline Snapshot Verification ({args.verify_snapshot}) ===")
        print(f"  Snapshot hygiene issues : {len(issues)}")
        for issue in issues[:10]:
            print(f"    - {issue}")
        return 1 if (args.strict and issues) else 0

    if not args.ssh_host:
        print("ERROR: Provide --ssh-host or set RSS_AUDIT_SSH_HOST.", file=sys.stderr)
        return 2

    py_src = REMOTE_AUDIT_SCRIPT.replace("__EXPORT_FLAG__", "True" if args.export_snapshot else "False")
    cmd = ["ssh", "-o", "BatchMode=yes", args.ssh_host, "docker exec -i rss-scroller-ai python3 -"]
    proc = subprocess.run(cmd, input=py_src, text=True, capture_output=True, timeout=90)
    if proc.returncode != 0:
        print(f"ERROR: Remote audit failed (rc={proc.returncode}): {proc.stderr.strip()}", file=sys.stderr)
        return proc.returncode

    data = json.loads(proc.stdout)
    report: dict[str, Any] = data["report"]
    live_x_issues = report.get("x_live_rss_issues", [])
    db_x_warnings = report.get("x_db_warnings", [])
    print(f"=== Live Content Audit ({report['article_count']} articles, {report['unread_count']} unread) ===")
    print(f"  Unread sponsor/ad leaks : {len(report['unread_ads'])}")
    for item in report["unread_ads"][:5]:
        print(f"    - [{item['id']}] {item['feed']}: {item['title']}")
    print(f"  Live /x/feed.xml issues : {len(live_x_issues)}")
    for item in live_x_issues[:5]:
        print(f"    - [{item['id']}] {item['issue']} {item.get('title', '')}")
    print(f"  Archived DB X warnings  : {len(db_x_warnings)} (historical, non-blocking)")
    for item in db_x_warnings[:5]:
        print(f"    - [{item['id']}] {item['issue']} {item.get('title', '')}")
    print(f"  Publisher stub warnings : {len(report['publisher_stubs'])}")
    for item in report["publisher_stubs"][:5]:
        print(f"    - [{item['id']}] {item['feed']} ({item['len']} chars): {item['title']}")

    snap_issues: list[str] = []
    if args.export_snapshot and data.get("snapshot"):
        out_path = os.path.abspath(args.export_snapshot)
        os.makedirs(os.path.dirname(out_path), exist_ok=True)
        with open(out_path, "w", encoding="utf-8") as fh:
            json.dump(data["snapshot"], fh)
        snap = data["snapshot"]
        snap_issues = verify_snapshot_file(out_path)
        print(
            f"Exported snapshot -> {out_path} "
            f"(feeds={len(snap['feeds'])}, entries={len(snap['entries'])}, discussions={len(snap['discussions'])}, issues={len(snap_issues)})"
        )
        for issue in snap_issues[:10]:
            print(f"    - {issue}")

    if args.strict and (report["unread_ads"] or live_x_issues or snap_issues):
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
