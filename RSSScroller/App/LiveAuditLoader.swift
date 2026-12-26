#if DEBUG
import Foundation
import RSSScrollerCore

/// Loads a sanitized live-data JSON snapshot (exported by `scripts/audit-live-content.py`)
/// so real iOS 27.1 iPhone Duo UI tests can exercise messy production entries without
/// requiring server credentials or mutating Tower state.
@MainActor
enum LiveAuditLoader {
    struct Snapshot: Decodable {
        struct DiscussionEnvelope: Decodable {
            let key: String
            let thread: DiscussionThread
        }

        let categories: [RSSCategory]
        let feeds: [RSSFeed]
        let entries: [RSSEntry]
        let counters: FeedCounters
        let triageScores: [TriagePrediction]
        let discussions: [DiscussionEnvelope]

        enum CodingKeys: String, CodingKey {
            case categories
            case feeds
            case entries
            case counters
            case triageScores = "triage_scores"
            case discussions
        }
    }

    @discardableResult
    static func applyIfPresent(to store: ScrollerStore) -> Bool {
        let envPath = ProcessInfo.processInfo.environment["RSS_AUDIT_SNAPSHOT"]
        let argPath: String? = {
            let args = CommandLine.arguments
            guard let idx = args.firstIndex(of: "--live-audit-snapshot"), idx + 1 < args.count else {
                return nil
            }
            return args[idx + 1]
        }()

        guard let rawPath = (envPath?.isEmpty == false ? envPath : argPath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: rawPath)) else {
            return false
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { dec in
            let container = try dec.singleValueContainer()
            let str = try container.decode(String.self)
            let isoFrac = ISO8601DateFormatter()
            isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = isoFrac.date(from: str) { return d }
            let iso = ISO8601DateFormatter()
            if let d = iso.date(from: str) { return d }
            return Date()
        }

        let snapshot: Snapshot
        do {
            snapshot = try decoder.decode(Snapshot.self, from: data)
        } catch {
            print("LIVE_AUDIT_SNAPSHOT_DECODE_FAILED: \(rawPath) error=\(error)")
            return false
        }

        store.isDemoMode = true
        store.isShowingServerSetup = false
        store.aiConnected = true
        store.preferences.themeMode = .dark
        store.preferences.defaultView = .magazine
        store.preferences.density = .compact
        store.preferences.scrollMode = .pagedStack
        store.preferences.groupStreamBySource = true
        store.preferences.hideSponsoredPosts = true
        store.categories = snapshot.categories
        store.feeds = snapshot.feeds
        store.counters = snapshot.counters
        store.allCachedEntriesByID = Dictionary(uniqueKeysWithValues: snapshot.entries.map { ($0.id, $0) })
        store.entries = snapshot.entries.sorted { $0.publishedAt > $1.publishedAt }
        store.triageScores = Dictionary(uniqueKeysWithValues: snapshot.triageScores.map { ($0.articleId, $0) })
        for disc in snapshot.discussions {
            let parts = disc.key.split(separator: "-", maxSplits: 1)
            if parts.count == 2,
               let kind = DiscussionKind(rawValue: String(parts[0])) {
                let target = DiscussionTarget(
                    kind: kind,
                    itemID: String(parts[1]),
                    commentsURL: URL(string: disc.thread.commentsURL) ?? URL(string: "https://news.ycombinator.com")!,
                    articleURL: URL(string: disc.thread.articleURL)
                )
                store.seedDiscussionCache(disc.thread, for: target)
            }
        }
        store.lastSyncDate = Date()

        // Optional deterministic screen selection for fast real-simulator screenshot capture.
        // Defer modal presentations slightly so UIKit finishes mounting the root shell cleanly.
        let screen = (ProcessInfo.processInfo.environment["RSS_AUDIT_SCREEN"] ?? "").lowercased()
        let ordered = store.entries
        if screen == "drawer" {
            store.isDrawerOpen = true
        } else if screen == "condensed" {
            store.debugInitialPage = 1
        } else if !screen.isEmpty && screen != "stream" {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                switch screen {
                case "triage":
                    store.isShowingTriage = true
                case "settings":
                    store.isShowingSettings = true
                case "article":
                    if let entry = ordered.first(where: { !$0.isXPost && !$0.isYouTubeVideo && DiscussionDetector.detect(entry: $0) == nil }) ?? ordered.first {
                        store.activeReaderEntries = ordered
                        store.activeReaderEntryID = entry.id
                    }
                case "hn":
                    if let entry = ordered.first(where: { DiscussionDetector.detect(entry: $0) != nil && !$0.title.localizedCaseInsensitiveContains("ask hn") }) ?? ordered.first(where: { DiscussionDetector.detect(entry: $0) != nil }) {
                        store.activeReaderEntries = ordered
                        store.activeReaderEntryID = entry.id
                    }
                case "ask-hn":
                    if let entry = ordered.first(where: { $0.title.localizedCaseInsensitiveContains("ask hn") }) ?? ordered.first(where: { DiscussionDetector.detect(entry: $0) != nil }) {
                        store.activeReaderEntries = ordered
                        store.activeReaderEntryID = entry.id
                    }
                case "x-post":
                    if let entry = ordered.first(where: { $0.isXPost && !$0.isXCluster }) ?? ordered.first(where: { $0.isXPost }) {
                        store.activeReaderEntries = ordered
                        store.activeReaderEntryID = entry.id
                    }
                default:
                    break
                }
            }
        }

        print("LIVE_AUDIT_SNAPSHOT_LOADED: screen=\(screen.isEmpty ? "stream" : screen) feeds=\(snapshot.feeds.count) entries=\(snapshot.entries.count) discussions=\(snapshot.discussions.count)")
        return true
    }
}
#endif
