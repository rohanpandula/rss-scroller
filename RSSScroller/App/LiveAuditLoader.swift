#if DEBUG
import Foundation
import RSSScrollerCore
#if os(iOS)
import QuartzCore
#endif

/// Loads a sanitized live-data JSON snapshot (exported by `scripts/audit-live-content.py`)
/// so real iOS 27.1 iPhone Duo (Closed/Open) and iPad 11" runs can exercise messy production
/// entries without requiring server credentials or mutating Tower state. Also runs rendered-text
/// hygiene assertions and an optional `CADisplayLink` frame-hitch probe.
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

    struct FPSProbeResult: Encodable {
        let frame_count: Int
        let duration_ms: Double
        let avg_fps: Double
        let p95_frame_ms: Double
        let max_frame_ms: Double
        let hitch_count: Int
    }

    struct AuditMetrics: Encodable {
        let screen: String
        let entries_count: Int
        let leaked_sponsors: [String]
        let leaked_entities: [String]
        let leaked_tco: [String]
        let empty_titles: [Int]
        var fps_probe: FPSProbeResult?
    }

    #if os(iOS)
    private static var activeProbe: AuditFrameProbe?
    #endif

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

        let screen = (ProcessInfo.processInfo.environment["RSS_AUDIT_SCREEN"] ?? "").lowercased()
        if screen == "overview-2" || screen == "overview-4" || screen == "overview-6" {
            let targetCount = Int(screen.split(separator: "-").last ?? "4") ?? 4
            // Pick diverse real entries across feeds (preferring rich content with images)
            var picked: [RSSEntry] = []
            var seenFeeds: Set<Int> = []
            for e in store.entries where !e.isXCluster && !seenFeeds.contains(e.feedId) {
                picked.append(e)
                seenFeeds.insert(e.feedId)
                if picked.count >= targetCount { break }
            }
            if picked.count < targetCount {
                let ids = Set(picked.map(\.id))
                for e in store.entries where !ids.contains(e.id) {
                    picked.append(e)
                    if picked.count >= targetCount { break }
                }
            }
            store.entries = picked
        }

        let metricsURL = URL(fileURLWithPath: rawPath)
            .deletingLastPathComponent()
            .appendingPathComponent("duo-audit-metrics.json")

        let baseMetrics = runContentHygieneChecks(snapshot: snapshot, screen: screen.isEmpty ? "stream" : screen)
        writeMetrics(baseMetrics, to: metricsURL)

        let ordered = store.entries
        if screen == "drawer" {
            store.isDrawerOpen = true
        } else if screen == "condensed" {
            store.debugInitialPage = 1
        } else if screen == "overview-2" || screen == "overview-4" || screen == "overview-6" {
            store.debugInitialPage = 0
        } else if screen == "all-done" {
            for id in store.allCachedEntriesByID.keys {
                store.allCachedEntriesByID[id]?.status = .read
            }
            store.entries = []
            store.isLoadingStream = false
            store.streamLoadFailed = false
        } else if screen == "loading" {
            store.entries = []
            store.isLoadingStream = true
            store.streamLoadFailed = false
        } else if !screen.isEmpty && screen != "stream" {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                switch screen {
                case "triage":
                    store.isShowingTriage = true
                case "settings", "settings-appearance":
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
                case "x-cluster":
                    if let entry = ordered.first(where: { $0.isXCluster }) ?? ordered.first(where: { $0.isXPost }) {
                        store.activeReaderEntries = ordered
                        store.activeReaderEntryID = entry.id
                    }
                case "share-sheet":
                    if let entry = ordered.first(where: { $0.isXCluster }) ?? ordered.first(where: { $0.isXPost }) ?? ordered.first {
                        store.debugShowShareSheet = true
                        store.activeReaderEntries = ordered
                        store.activeReaderEntryID = entry.id
                    }
                default:
                    break
                }
            }
        }

        #if os(iOS)
        if ProcessInfo.processInfo.environment["RSS_AUDIT_FPS_PROBE"] == "1" {
            let probe = AuditFrameProbe(store: store, baseMetrics: baseMetrics, metricsURL: metricsURL)
            activeProbe = probe
            probe.start()
        }
        #endif

        print(
            "LIVE_AUDIT_SNAPSHOT_LOADED: screen=\(screen.isEmpty ? "stream" : screen) " +
            "feeds=\(snapshot.feeds.count) entries=\(snapshot.entries.count) discussions=\(snapshot.discussions.count) " +
            "sponsors=\(baseMetrics.leaked_sponsors.count) entities=\(baseMetrics.leaked_entities.count) tco=\(baseMetrics.leaked_tco.count)"
        )
        return true
    }

    private static func runContentHygieneChecks(snapshot: Snapshot, screen: String) -> AuditMetrics {
        let badEntities = ["&#x27;", "&#39;", "&amp;gt;", "&amp;lt;", "&amp;amp;", "&quot;"]
        var leakedSponsors: [String] = []
        var leakedEntities: [String] = []
        var leakedTco: [String] = []
        var emptyTitles: [Int] = []

        for entry in snapshot.entries {
            if entry.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                emptyTitles.append(entry.id)
            }
            if SponsorFilter.isSponsoredAd(title: entry.title, url: entry.url, contentHTML: entry.content) {
                leakedSponsors.append("[\(entry.id)] \(entry.title)")
            }
            if entry.isXPost && !entry.isXCluster {
                let parsed = XPostFormatter.parseSinglePost(entry: entry)
                let joined = parsed.paragraphs.flatMap { $0 }.map { run -> String in
                    switch run {
                    case .plain(let s), .bold(let s), .italic(let s), .code(let s):
                        return s
                    case .link(let label, let url):
                        return "\(label) \(url.absoluteString)"
                    }
                }.joined(separator: " ")
                for marker in badEntities where joined.contains(marker) {
                    leakedEntities.append("x:\(entry.id):\(marker)")
                }
                if joined.contains("https://t.co/") || joined.contains("http://t.co/") {
                    leakedTco.append("x:\(entry.id)")
                }
            }
        }

        for disc in snapshot.discussions {
            let decodedSelf = HTMLContentParser.decodeHTMLEntities(disc.thread.selfText)
            for marker in badEntities where decodedSelf.contains(marker) {
                leakedEntities.append("disc:\(disc.key):self:\(marker)")
            }
            for comment in disc.thread.comments {
                let decoded = HTMLContentParser.decodeHTMLEntities(comment.text)
                for marker in badEntities where decoded.contains(marker) {
                    leakedEntities.append("disc:\(disc.key):comment:\(marker)")
                    break
                }
            }
        }

        return AuditMetrics(
            screen: screen,
            entries_count: snapshot.entries.count,
            leaked_sponsors: leakedSponsors,
            leaked_entities: leakedEntities,
            leaked_tco: leakedTco,
            empty_titles: emptyTitles,
            fps_probe: nil
        )
    }

    fileprivate static func writeMetrics(_ metrics: AuditMetrics, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let encoded = try? encoder.encode(metrics) {
            try? encoded.write(to: url, options: .atomic)
        }
    }

    #if os(iOS)
    @MainActor
    private final class AuditFrameProbe: NSObject {
        private weak var store: ScrollerStore?
        private var metrics: AuditMetrics
        private let metricsURL: URL
        private var displayLink: CADisplayLink?
        private var startTimestamp: CFTimeInterval = 0
        private var lastTimestamp: CFTimeInterval = 0
        private var warmupRemaining = 2
        private var frameDurationsMs: [Double] = []
        private var finished = false

        init(store: ScrollerStore, baseMetrics: AuditMetrics, metricsURL: URL) {
            self.store = store
            self.metrics = baseMetrics
            self.metricsURL = metricsURL
        }

        func start() {
            // Delay slightly so initial window & SwiftUI tree finish mounting.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard let self, !self.finished else { return }
                let link = CADisplayLink(target: self, selector: #selector(self.tick(_:)))
                link.add(to: .main, forMode: .common)
                self.displayLink = link

                // Drive real page transitions during the ~1.8s probe window.
                try? await Task.sleep(for: .milliseconds(350))
                self.store?.debugInitialPage = 1
                try? await Task.sleep(for: .milliseconds(400))
                self.store?.debugInitialPage = 2
                try? await Task.sleep(for: .milliseconds(400))
                self.store?.debugInitialPage = 0
                try? await Task.sleep(for: .milliseconds(650))
                self.finish()
            }
        }

        @objc private func tick(_ link: CADisplayLink) {
            guard !finished else { return }
            let ts = link.timestamp
            if warmupRemaining > 0 {
                warmupRemaining -= 1
                lastTimestamp = ts
                startTimestamp = ts
                return
            }
            if lastTimestamp > 0 {
                let dtMs = (ts - lastTimestamp) * 1000.0
                if dtMs > 0 && dtMs < 5000 {
                    frameDurationsMs.append(dtMs)
                }
            }
            lastTimestamp = ts
        }

        private func finish() {
            guard !finished else { return }
            finished = true
            displayLink?.invalidate()
            displayLink = nil
            store?.debugInitialPage = 0

            let count = frameDurationsMs.count
            let totalMs = frameDurationsMs.reduce(0, +)
            let avgFPS = totalMs > 0 ? (Double(count) * 1000.0 / totalMs) : 0
            let sorted = frameDurationsMs.sorted()
            let p95 = count > 0 ? sorted[min(count - 1, Int(Double(count - 1) * 0.95))] : 0
            let maxMs = sorted.last ?? 0
            let hitches = frameDurationsMs.filter { $0 > 20.0 }.count

            metrics.fps_probe = FPSProbeResult(
                frame_count: count,
                duration_ms: (totalMs * 10).rounded() / 10,
                avg_fps: (avgFPS * 10).rounded() / 10,
                p95_frame_ms: (p95 * 10).rounded() / 10,
                max_frame_ms: (maxMs * 10).rounded() / 10,
                hitch_count: hitches
            )
            LiveAuditLoader.writeMetrics(metrics, to: metricsURL)
            LiveAuditLoader.activeProbe = nil
            print(
                "LIVE_AUDIT_FPS_PROBE: frames=\(count) avg_fps=\(metrics.fps_probe!.avg_fps) " +
                "p95_ms=\(metrics.fps_probe!.p95_frame_ms) max_ms=\(metrics.fps_probe!.max_frame_ms) hitches=\(hitches)"
            )
        }
    }
    #endif
}
#endif
