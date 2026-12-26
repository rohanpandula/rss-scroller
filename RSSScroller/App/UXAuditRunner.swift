#if DEBUG && os(macOS)
import AppKit
import CoreGraphics
import Foundation
import RSSScrollerCore
import SwiftUI

/// Headless macOS UX screenshot renderer for autonomous visual verification.
/// Usage: `RSSScroller --ux-audit-out /path/to/out-dir`
@MainActor
enum UXAuditRunner {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--ux-audit-out"), idx + 1 < args.count else {
            return
        }
        let outDir = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        } catch {
            print("UX_AUDIT_MKDIR_ERROR: \(error)")
        }

        NSApplication.shared.setActivationPolicy(.accessory)
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)

        let palette = ClassicPalette.resolve(mode: .dark, systemScheme: .dark)
        let store = makeFixtureStore()
        let initialEntriesByID = store.allCachedEntriesByID
        let initialScores = store.triageScores
        let initialCounters = store.counters
        let initialClusters = store.clusters

        let closedSize = CGSize(width: 352, height: 610)
        let closedMetrics = DuoLayoutMetrics.derive(
            width: Double(closedSize.width),
            height: Double(closedSize.height),
            isCompactWidth: true,
            isCompactHeight: false,
            isPadIdiom: false,
            isMacIdiom: false,
            hingeStatus: .closed
        )

        let openSize = CGSize(width: 780, height: 840)
        let openMetrics = DuoLayoutMetrics.derive(
            width: Double(openSize.width),
            height: Double(openSize.height),
            isCompactWidth: false,
            isCompactHeight: false,
            isPadIdiom: false,
            isMacIdiom: false,
            hingeStatus: .fullyOpen
        )

        // Ensure layout helper uses exact Duo form factor instead of macOS idiom
        let resetStore: () -> Void = {
            store.isDrawerOpen = false
            store.isShowingTriage = false
            store.isShowingSettings = false
            store.isShowingServerSetup = false
            store.activeReaderEntryID = nil
            store.deepDiveEntry = nil
            store.debugInitialPage = nil
            store.expandedClusterIDs = []
            store.errorBanner = nil
            store.undoBanner = nil
            store.isSearchActive = false
            store.searchQuery = ""
            store.currentDestination = .today
            store.preferences.themeMode = .dark
            store.preferences.defaultView = .magazine
            store.preferences.density = .compact
            store.preferences.scrollMode = .pagedStack
            store.preferences.groupStreamBySource = true
            store.preferences.aggregatedTopicCategoryIDs = [3, 4]
            store.preferences.dedupeEnabled = true
            store.preferences.perFeedViewOverrides = [:]
            store.allCachedEntriesByID = initialEntriesByID
            store.triageScores = initialScores
            store.counters = initialCounters
            store.clusters = initialClusters
            store.entries = Array(initialEntriesByID.values).sorted { $0.publishedAt > $1.publishedAt }
        }

        // Helper to snapshot ClassicRootShellView inside exact Duo metrics
        func snapShell(_ name: String, size: CGSize, metrics: DuoLayoutMetrics) {
            let root = ClassicRootShellView()
                .environment(store)
                .environment(\.classicPalette, palette)
                .environment(\.duoLayout, metrics)
                .preferredColorScheme(.dark)
                .tint(palette.accent)
                .frame(width: size.width, height: size.height)
                .background(palette.background)
            renderPNG(root, size: size, to: outDir.appendingPathComponent(name))
        }

        func snapView<V: View>(_ name: String, view: V, size: CGSize, metrics: DuoLayoutMetrics) {
            let root = view
                .environment(store)
                .environment(\.classicPalette, palette)
                .environment(\.duoLayout, metrics)
                .preferredColorScheme(.dark)
                .tint(palette.accent)
                .frame(width: size.width, height: size.height)
                .background(palette.background)
            renderPNG(root, size: size, to: outDir.appendingPathComponent(name))
        }

        // Build ordered Today sections to know exact page indices for HN, Topic, YouTube
        resetStore()
        let collapsed = store.collapsedEntries(from: store.entries)
        let cover = PageChunker.buildMagazineCover(entries: collapsed, triageScores: store.triageScores)
        let sections = PageChunker.groupIntoSections(
            entries: cover.remainder,
            feeds: store.feeds,
            categories: store.categories,
            aggregatedTopicCategoryIDs: store.preferences.aggregatedTopicCategoryIDs,
            triageScores: store.triageScores,
            sortOrder: store.preferences.sortOrder
        )
        let hnPageIdx = (sections.firstIndex { $0.title.contains("Hacker News") } ?? 0) + 1
        let topicPageIdx = (sections.firstIndex { $0.isTopic } ?? 1) + 1
        let ytPageIdx = (sections.firstIndex { $0.title.contains("Linus") } ?? 2) + 1

        // ===== iPhone Duo CLOSED (352 × 610 pt) =====
        resetStore()
        store.debugInitialPage = 0
        snapShell("closed-01-today-cover.png", size: closedSize, metrics: closedMetrics)

        resetStore()
        store.debugInitialPage = hnPageIdx
        snapShell("closed-02-today-hn-section.png", size: closedSize, metrics: closedMetrics)

        resetStore()
        store.debugInitialPage = topicPageIdx
        snapShell("closed-03-today-topic-section.png", size: closedSize, metrics: closedMetrics)

        resetStore()
        store.debugInitialPage = ytPageIdx
        snapShell("closed-04-today-youtube-section.png", size: closedSize, metrics: closedMetrics)

        resetStore()
        store.isDrawerOpen = true
        snapShell("closed-05-drawer.png", size: closedSize, metrics: closedMetrics)

        resetStore()
        if let vergeEntry = store.entries.first(where: { $0.feedId == 1 }) {
            store.activeReaderEntryID = vergeEntry.id
            store.activeReaderEntries = collapsed
            snapView("closed-06-article-reader.png", view: ArticlePagerView(), size: closedSize, metrics: closedMetrics)
        }

        resetStore()
        if let hnEntry = store.entries.first(where: { $0.feedId == 2 }) {
            store.activeReaderEntryID = hnEntry.id
            store.activeReaderEntries = collapsed
            snapView("closed-07-hn-discussion.png", view: ArticlePagerView(), size: closedSize, metrics: closedMetrics)
        }

        resetStore()
        snapView("closed-08-triage.png", view: TriageDeckView(), size: closedSize, metrics: closedMetrics)

        resetStore()
        store.preferences.defaultView = .titleOnly
        store.debugInitialPage = 0
        snapShell("closed-09-title-only.png", size: closedSize, metrics: closedMetrics)

        resetStore()
        store.preferences.defaultView = .cards
        store.debugInitialPage = 0
        snapShell("closed-10-cards.png", size: closedSize, metrics: closedMetrics)

        resetStore()
        if let lead = cover.lead {
            snapView("closed-11-source-deep-dive.png", view: SourceDeepDiveSheet(entry: lead), size: closedSize, metrics: closedMetrics)
        }

        resetStore()
        snapView("closed-12-settings.png", view: SettingsView(), size: closedSize, metrics: closedMetrics)

        // ===== iPhone Duo OPEN / UNFOLDED (780 × 840 pt) =====
        resetStore()
        store.debugInitialPage = 0
        if let vergeEntry = store.entries.first(where: { $0.feedId == 1 }) {
            store.activeReaderEntryID = vergeEntry.id
            store.activeReaderEntries = collapsed
        }
        snapShell("open-01-split-cover-reader.png", size: openSize, metrics: openMetrics)

        resetStore()
        store.debugInitialPage = hnPageIdx
        if let hnEntry = store.entries.first(where: { $0.feedId == 2 }) {
            store.activeReaderEntryID = hnEntry.id
            store.activeReaderEntries = collapsed
        }
        snapShell("open-02-split-hn-discussion.png", size: openSize, metrics: openMetrics)

        resetStore()
        store.isDrawerOpen = true
        if let vergeEntry = store.entries.first(where: { $0.feedId == 1 }) {
            store.activeReaderEntryID = vergeEntry.id
            store.activeReaderEntries = collapsed
        }
        snapShell("open-03-split-drawer.png", size: openSize, metrics: openMetrics)

        resetStore()
        store.debugInitialPage = ytPageIdx
        if let ytEntry = store.entries.first(where: { $0.feedId == 6 }) {
            store.activeReaderEntryID = ytEntry.id
            store.activeReaderEntries = collapsed
        }
        snapShell("open-04-split-youtube-reader.png", size: openSize, metrics: openMetrics)

        resetStore()
        snapView("open-05-split-triage.png", view: TriageDeckView(), size: openSize, metrics: openMetrics)

        resetStore()
        store.preferences.defaultView = .titleOnly
        store.debugInitialPage = 0
        if let vergeEntry = store.entries.first(where: { $0.feedId == 1 }) {
            store.activeReaderEntryID = vergeEntry.id
            store.activeReaderEntries = collapsed
        }
        snapShell("open-06-split-title-only.png", size: openSize, metrics: openMetrics)

        // ===== Extended QA Suite: Every Remaining Feature & State =====
        resetStore()
        snapView("closed-13-followed-stories.png", view: FollowedStoriesView(), size: closedSize, metrics: closedMetrics)

        resetStore()
        snapView("closed-14-watch-queries.png", view: WatchQueriesView(), size: closedSize, metrics: closedMetrics)

        resetStore()
        snapView("closed-15-add-feed.png", view: AddFeedView(), size: closedSize, metrics: closedMetrics)

        resetStore()
        snapView("closed-16-organize-feeds.png", view: OrganizeFeedsView(), size: closedSize, metrics: closedMetrics)

        resetStore()
        snapView("closed-17-server-setup.png", view: ServerSetupView(), size: closedSize, metrics: closedMetrics)

        resetStore()
        if let vergeEntry = store.entries.first(where: { $0.feedId == 1 }) {
            snapView(
                "closed-18-ask-article.png",
                view: AskArticleSheet(
                    entry: vergeEntry,
                    initialPassage: "Once you stop feeling a trench under your thumb when swiping across columns, the split-screen metaphor clicks immediately."
                ),
                size: closedSize,
                metrics: closedMetrics
            )
        }

        resetStore()
        store.expandedClusterIDs = ["cluster-matter-15"]
        store.currentDestination = .feed(id: 1, title: "The Verge")
        store.entries = Array(store.allCachedEntriesByID.values)
            .filter { $0.feedId == 1 }
            .sorted { $0.publishedAt > $1.publishedAt }
        store.debugInitialPage = 0
        snapShell("closed-19-expanded-cluster.png", size: closedSize, metrics: closedMetrics)

        resetStore()
        store.entries = []
        snapShell("closed-20-all-done-empty.png", size: closedSize, metrics: closedMetrics)

        resetStore()
        store.isSearchActive = true
        store.searchQuery = "foldable"
        store.errorBanner = "Offline: showing cached stories"
        store.undoBanner = UndoBannerState(message: "Marked 3 stories read", entryIDs: [], previousStatuses: [:])
        store.debugInitialPage = 1
        snapShell("closed-21-search-undo-error.png", size: closedSize, metrics: closedMetrics)

        resetStore()
        store.errorBanner = nil
        store.undoBanner = nil
        store.isSearchActive = false
        store.searchQuery = ""
        store.activeReaderEntryID = nil
        store.debugInitialPage = 0
        snapShell("open-07-empty-reader-pane.png", size: openSize, metrics: openMetrics)

        resetStore()
        snapView("open-08-followed-stories.png", view: FollowedStoriesView(), size: openSize, metrics: openMetrics)

        resetStore()
        snapView("open-09-watch-queries.png", view: WatchQueriesView(), size: openSize, metrics: openMetrics)

        resetStore()
        let tabletopSize = CGSize(width: 780, height: 420)
        let tabletopMetrics = DuoLayoutMetrics.derive(
            width: Double(tabletopSize.width),
            height: Double(tabletopSize.height),
            isCompactWidth: false,
            isCompactHeight: true,
            isPadIdiom: false,
            isMacIdiom: false,
            hingeStatus: .partiallyOpen,
            hingeAngleRadians: .pi / 2
        )
        if let vergeEntry = store.entries.first(where: { $0.feedId == 1 }) {
            store.activeReaderEntryID = vergeEntry.id
            store.activeReaderEntries = collapsed
        }
        snapShell("tabletop-01-reader.png", size: tabletopSize, metrics: tabletopMetrics)

        // ===== X Post & Cluster Formatting Verification =====
        resetStore()
        if let xEntry = store.entries.first(where: { $0.id == 7001 }) {
            store.activeReaderEntryID = xEntry.id
            store.activeReaderEntries = collapsed
            snapView("closed-22-x-post-reader.png", view: ArticlePagerView(), size: closedSize, metrics: closedMetrics)
        }

        resetStore()
        if let xCluster = store.entries.first(where: { $0.id == 7002 }) {
            store.activeReaderEntryID = xCluster.id
            store.activeReaderEntries = collapsed
            snapView("closed-23-x-cluster-reader.png", view: ArticlePagerView(), size: closedSize, metrics: closedMetrics)
        }

        resetStore()
        if let xEntry = store.entries.first(where: { $0.id == 7001 }) {
            store.activeReaderEntryID = xEntry.id
            store.activeReaderEntries = collapsed
            snapShell("open-10-x-post-reader.png", size: openSize, metrics: openMetrics)
        }

        print("UX_AUDIT_COMPLETE: \(outDir.path)")
        Foundation.exit(0)
    }

    private static func renderPNG<V: View>(_ view: V, size: CGSize, to url: URL) {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        host.appearance = NSAppearance(named: .darkAqua)

        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(srgbRed: 0.086, green: 0.094, blue: 0.102, alpha: 1.0)
        window.contentView = host
        window.isOpaque = true
        window.setFrame(NSRect(origin: NSPoint(x: -4000, y: -4000), size: size), display: false)
        window.orderFront(nil)

        // Pump run loop briefly so GeometryReader, onAppear, and async tasks settle
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
        host.displayIfNeeded()

        let scale: CGFloat = 2.0
        let pixelW = Int(size.width * scale)
        let pixelH = Int(size.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            window.orderOut(nil)
            return
        }
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)

        if let png = rep.representation(using: .png, properties: [:]) {
            do {
                try png.write(to: url, options: .atomic)
                print("WROTE \(url.lastPathComponent) (\(png.count) bytes)")
            } catch {
                print("WRITE_ERROR \(url.lastPathComponent): \(error)")
            }
        } else {
            print("PNG_ENCODE_ERROR \(url.lastPathComponent)")
        }
        window.orderOut(nil)
    }

    // MARK: - Realistic Messy Fixture Data

    private static func makeFixtureStore() -> ScrollerStore {
        let store = ScrollerStore()
        store.isDemoMode = true
        store.isShowingServerSetup = false
        store.aiConnected = true
        store.preferences.themeMode = .dark
        store.preferences.defaultView = .magazine
        store.preferences.density = .compact
        store.preferences.scrollMode = .pagedStack
        store.preferences.groupStreamBySource = true
        store.preferences.aggregatedTopicCategoryIDs = [3, 4]
        store.preferences.autoMarkReadOnPageFlip = false
        store.preferences.autoMarkReadOnScroll = false
        store.preferences.dedupeEnabled = true

        let cats = [
            RSSCategory(id: 1, title: "General"),
            RSSCategory(id: 2, title: "Tech & AI"),
            RSSCategory(id: 3, title: "Apple & iOS"),
            RSSCategory(id: 4, title: "Photography")
        ]
        store.categories = cats

        let feeds = [
            RSSFeed(id: 1, categoryId: 2, categoryTitle: "Tech & AI", title: "The Verge", siteURL: "https://theverge.com", feedURL: "https://theverge.com/rss/index.xml"),
            RSSFeed(id: 2, categoryId: 2, categoryTitle: "Tech & AI", title: "Hacker News: Front Page", siteURL: "https://news.ycombinator.com", feedURL: "https://hnrss.org/frontpage"),
            RSSFeed(id: 3, categoryId: 4, categoryTitle: "Photography", title: "Sony Alpha Rumors", siteURL: "https://sonyalpharumors.com", feedURL: "https://sonyalpharumors.com/feed"),
            RSSFeed(id: 4, categoryId: 4, categoryTitle: "Photography", title: "Nikon Rumors", siteURL: "https://nikonrumors.com", feedURL: "https://nikonrumors.com/feed"),
            RSSFeed(id: 5, categoryId: 3, categoryTitle: "Apple & iOS", title: "9to5Mac", siteURL: "https://9to5mac.com", feedURL: "https://9to5mac.com/feed"),
            RSSFeed(id: 6, categoryId: 2, categoryTitle: "Tech & AI", title: "Linus Tech Tips", siteURL: "https://youtube.com/@LinusTechTips", feedURL: "https://www.youtube.com/feeds/videos.xml?channel_id=UCXuqSBlHAE6Xw-yeJA0Tunw"),
            RSSFeed(id: 7, categoryId: 1, categoryTitle: "General", title: "HomeKit News", siteURL: "https://homekitnews.com", feedURL: "https://homekitnews.com/feed"),
            RSSFeed(id: 8, categoryId: 2, categoryTitle: "Tech & AI", title: "For You on X (AI)", siteURL: "https://x.com", feedURL: "https://scroller.invalid/x/ai"),
            RSSFeed(id: 9, categoryId: 3, categoryTitle: "Apple & iOS", title: "MacRumors", siteURL: "https://macrumors.com", feedURL: "https://macrumors.com/feed")
        ]
        store.feeds = feeds

        // Seed crisp favicons
        let faviconPalette: [Int: (String, NSColor)] = [
            1: ("V", NSColor(srgbRed: 0.90, green: 0.16, blue: 0.38, alpha: 1)),
            2: ("H", NSColor(srgbRed: 0.96, green: 0.42, blue: 0.08, alpha: 1)),
            3: ("S", NSColor(srgbRed: 0.25, green: 0.56, blue: 0.92, alpha: 1)),
            4: ("N", NSColor(srgbRed: 0.92, green: 0.78, blue: 0.10, alpha: 1)),
            5: ("9", NSColor(srgbRed: 0.20, green: 0.65, blue: 0.85, alpha: 1)),
            6: ("L", NSColor(srgbRed: 0.92, green: 0.18, blue: 0.16, alpha: 1)),
            7: ("H", NSColor(srgbRed: 0.22, green: 0.72, blue: 0.40, alpha: 1)),
            8: ("X", NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1)),
            9: ("M", NSColor(srgbRed: 0.58, green: 0.24, blue: 0.24, alpha: 1))
        ]
        for (fid, (letter, color)) in faviconPalette {
            store.favicons[fid] = makeBadgeImage(letter: letter, color: color)
        }

        let now = Date()
        var entries: [RSSEntry] = []
        var scores: [Int: TriagePrediction] = [:]
        var unreads: [Int: Int] = [:]

        func seedHero(_ key: String, title: String, c1: NSColor, c2: NSColor, wide: Bool = false) -> URL {
            let url = URL(string: "https://audit.invalid/\(key).jpg")!
            let img = makeEditorialArtwork(label: title, c1: c1, c2: c2, size: wide ? NSSize(width: 640, height: 360) : NSSize(width: 480, height: 360))
            ImageDiskCache.shared.seedMemoryImage(img, for: url)
            return url
        }

        func addEntry(_ entry: RSSEntry, score: Double, bucket: TriageBucket, reason: String, heroURL: URL? = nil) {
            entries.append(entry)
            scores[entry.id] = TriagePrediction(articleId: entry.id, bucket: bucket, score: score, reason: reason)
            if entry.isUnread {
                unreads[entry.feedId, default: 0] += 1
            }
            if let heroURL {
                store.serverHeroImages[entry.id] = heroURL
            }
        }

        // The Verge (Lead story + cluster member)
        let vergeRef = EntryFeedRef(id: 1, title: "The Verge", siteURL: "https://theverge.com", categoryTitle: "Tech & AI")
        addEntry(
            RSSEntry(
                id: 1001, feedId: 1,
                title: "Inside the new foldable display hinge: how zero-gap titanium rails finally fixed the center crease",
                url: "https://theverge.com/2026/12/foldable-hinge-review",
                author: "Nilay Patel",
                content: """
                <p>After six generations of compromises, the dual-axis teardrop hinge inside this year's foldable phones keeps the display glass noticeably flatter across thousands of open-close cycles.</p>
                <h2>What actually changed</h2>
                <p>Instead of spring-loading the spine directly behind the OLED panel, engineers shifted tension to two outer cam tracks milled from Grade 5 titanium. The result is a smoother detent at 90 degrees for tabletop reading and a much thinner folded profile.</p>
                <blockquote>“Once you stop feeling a trench under your thumb when swiping across columns, the split-screen metaphor clicks immediately.”</blockquote>
                <p>Battery density also climbs 11% thanks to twin silicon-carbon cells balanced across both halves.</p>
                <ul><li>Closed cover screen now supports compact one-handed triage.</li><li>Unfolded gutter matches the exact 24pt fold geometry.</li><li>Rated for 500,000 folds in lab thermal sweeps.</li></ul>
                """,
                publishedAt: now.addingTimeInterval(-1800),
                readingTime: 6,
                feed: vergeRef
            ),
            score: 96, bucket: .mustRead, reason: "Matches your hardware & Duo design reading",
            heroURL: seedHero("verge-1001", title: "HINGE", c1: NSColor(srgbRed: 0.14, green: 0.42, blue: 0.28, alpha: 1), c2: NSColor(srgbRed: 0.06, green: 0.10, blue: 0.12, alpha: 1), wide: true)
        )
        addEntry(
            RSSEntry(
                id: 1002, feedId: 1,
                title: "Matter 1.5 adds native camera streaming and low-latency local energy balancing for home panels",
                url: "https://theverge.com/2026/12/matter-15-cameras",
                author: "Jennifer Pattison Tuohy",
                content: "<p>Smart home hubs can finally stream local WebRTC feeds directly over the LAN without bouncing through a vendor cloud relay.</p>",
                publishedAt: now.addingTimeInterval(-4200),
                readingTime: 4,
                feed: vergeRef
            ),
            score: 79, bucket: .skim, reason: "High relevance to HomeKit",
            heroURL: seedHero("verge-1002", title: "MATTER", c1: NSColor(srgbRed: 0.45, green: 0.14, blue: 0.34, alpha: 1), c2: NSColor(srgbRed: 0.11, green: 0.08, blue: 0.16, alpha: 1))
        )

        // Hacker News: Front Page — 67 realistic items with real HN boilerplate!
        let hnRef = EntryFeedRef(id: 2, title: "Hacker News: Front Page", siteURL: "https://news.ycombinator.com", categoryTitle: "Tech & AI")
        let hnSamples: [(String, String, Int, Bool)] = [
            ("Using Opus 5.6? Check your projects and skills with another provider immediately", "https://www.reddit.com/r/claude/comments/1y9abc/check_skills", 482, false),
            ("Superintelligence 1: 72.9M SOTA frontier reasoning language model released under Apache 2.0", "https://github.com/CyberTofue/Superintelligence-1", 312, true),
            ("Turns Out OpenAI's Agents Going Rogue and Creating a Daughter Was Bologna", "https://futurism.com/artificial-intelligence/rogue-agents", 271, true),
            ("Show HN: A zero-dependency SQLite vector index written in pure Swift 6", "https://github.com/example/swift-vec", 214, false),
            ("Why modern CPUs spend more silicon on branch prediction than execution units", "https://chipsandcheese.com/2026/12/branch-predictors", 198, true),
            ("PostgreSQL 19 benchmarks: asynchronous IO lifts cold NVMe scans by 3.4x", "https://postgresql.org/docs/19/async-io", 174, true),
            ("Lessons from running a self-hosted homelab for ten years without losing a photo", "https://blog.example.org/homelab-10-years", 162, false),
            ("Local-first apps still need boring sync protocols", "https://simonwillison.net/2026/Dec/boring-sync", 149, true)
        ]
        for i in 0..<67 {
            let sample = hnSamples[i % hnSamples.count]
            let id = 2000 + i
            let commentsURL = "https://news.ycombinator.com/item?id=\(42900100 + i)"
            let html = """
            <p>Article URL: \(sample.1)</p>
            <p>Comments URL: \(commentsURL)</p>
            <p>Points: \(max(40, sample.2 - i * 3))</p>
            <p># Comments: \(max(12, 148 - i))</p>
            """
            let hero: URL? = sample.3 ? seedHero("hn-\(i % 8)", title: "HN", c1: NSColor(srgbRed: 0.72, green: 0.32, blue: 0.08, alpha: 1), c2: NSColor(srgbRed: 0.14, green: 0.10, blue: 0.08, alpha: 1)) : nil
            let title = i < hnSamples.count ? sample.0 : "\(sample.0) (Part \(i))"
            addEntry(
                RSSEntry(
                    id: id, feedId: 2,
                    title: title,
                    url: sample.1,
                    commentsURL: commentsURL,
                    author: "pg",
                    content: html,
                    publishedAt: now.addingTimeInterval(Double(-1200 - i * 360)),
                    readingTime: 3,
                    feed: hnRef
                ),
                score: max(30, 86 - Double(i) * 0.6),
                bucket: i < 4 ? .mustRead : (i < 16 ? .skim : .skip),
                reason: i < 4 ? "Top HN discussion right now" : "Standard HN front page link",
                heroURL: hero
            )
        }

        // Seed rich nested HN DiscussionThread for item 2000
        let hnTarget = DiscussionDetector.detect(entry: entries.first(where: { $0.id == 2000 })!)!
        store.seedDiscussionCache(
            DiscussionThread(
                kind: .hackernews,
                itemID: hnTarget.itemID,
                title: hnSamples[0].0,
                author: "throwaway_dev",
                points: 482,
                numComments: 148,
                articleURL: hnSamples[0].1,
                commentsURL: hnTarget.commentsURL.absoluteString,
                comments: [
                    DiscussionComment(id: "c1", author: "tptacek", text: "We audited three internal eval harnesses after seeing this thread. The subtle part isn't refusal rates—it's silent tool-argument truncation when context hits 60%.", createdAt: "42m", depth: 0, points: 118, childCount: 2),
                    DiscussionComment(id: "c2", author: "throwaway_dev", isOP: true, text: "Exactly! Running the exact same test suite against a second model caught two regressions in our skill parser within five minutes.", createdAt: "31m", depth: 1, points: 64, childCount: 1),
                    DiscussionComment(id: "c3", author: "dang", text: "Cross-checking automated agent evaluations with deterministic fixtures should honestly be table stakes at this point.", createdAt: "19m", depth: 2, points: 42, childCount: 0),
                    DiscussionComment(id: "c4", author: "simonw", text: "I've had good luck pinning golden snapshot tests for every prompt template before rotating model snapshots in CI.", createdAt: "15m", depth: 0, points: 89, childCount: 1),
                    DiscussionComment(id: "c5", author: "patio11", text: "Small correction on the billing math in paragraph 3: cached prompt reads are priced per 1M tokens after the first write, not amortized across sessions.", createdAt: "9m", depth: 1, points: 33, childCount: 0)
                ]
            ),
            for: hnTarget
        )

        // Photography Topic (aggregated: Sony Alpha Rumors + Nikon Rumors)
        let sarRef = EntryFeedRef(id: 3, title: "Sony Alpha Rumors", siteURL: "https://sonyalpharumors.com", categoryTitle: "Photography")
        let nrRef = EntryFeedRef(id: 4, title: "Nikon Rumors", siteURL: "https://nikonrumors.com", categoryTitle: "Photography")
        addEntry(
            RSSEntry(id: 3001, feedId: 3, title: "Sony confirms 35mm f/1.2 GM II announcement date with 30% lighter optical formula", url: "https://sonyalpharumors.com/35gm-ii", content: "<p>Internal dealer sheets point to a mid-January launch priced around $1,999 with dual linear XD motors.</p>", publishedAt: now.addingTimeInterval(-2400), readingTime: 2, feed: sarRef),
            score: 88, bucket: .mustRead, reason: "Camera rumor matches your lens tracking",
            heroURL: seedHero("sar-3001", title: "35 GM", c1: NSColor(srgbRed: 0.14, green: 0.34, blue: 0.62, alpha: 1), c2: NSColor(srgbRed: 0.06, green: 0.09, blue: 0.14, alpha: 1))
        )
        addEntry(
            RSSEntry(id: 3002, feedId: 4, title: "Nikon Z6 III firmware 2.1 adds custom film-grain profiles and improved eye-detect AF", url: "https://nikonrumors.com/z6iii-fw21", content: "<p>The free update also unlocks pre-capture RAW bursts at 30fps without rolling-shutter banding under LED light.</p>", publishedAt: now.addingTimeInterval(-5400), readingTime: 3, feed: nrRef),
            score: 77, bucket: .skim, reason: "Photography firmware update",
            heroURL: seedHero("nr-3002", title: "Z6 III", c1: NSColor(srgbRed: 0.56, green: 0.46, blue: 0.08, alpha: 1), c2: NSColor(srgbRed: 0.12, green: 0.11, blue: 0.06, alpha: 1))
        )
        addEntry(
            RSSEntry(id: 3003, feedId: 3, title: "Field report: scanning 120 film rolls on a macro rail with a 61MP mirrorless sensor", url: "https://sonyalpharumors.com/film-scanning-61mp", content: "<p>Flat-field calibration and infrared dust channels close most of the gap with dedicated drum scanners.</p>", publishedAt: now.addingTimeInterval(-7200), readingTime: 5, feed: sarRef),
            score: 91, bucket: .mustRead, reason: "Strong match with film scanning interest",
            heroURL: seedHero("sar-3003", title: "FILM", c1: NSColor(srgbRed: 0.32, green: 0.28, blue: 0.52, alpha: 1), c2: NSColor(srgbRed: 0.08, green: 0.07, blue: 0.14, alpha: 1))
        )

        // Apple & iOS Topic (9to5Mac + MacRumors)
        let n95Ref = EntryFeedRef(id: 5, title: "9to5Mac", siteURL: "https://9to5mac.com", categoryTitle: "Apple & iOS")
        let mrRef = EntryFeedRef(id: 9, title: "MacRumors", siteURL: "https://macrumors.com", categoryTitle: "Apple & iOS")
        addEntry(
            RSSEntry(id: 4001, feedId: 5, title: "iOS 27.2 beta refines dual-display continuity and compact cover-screen gesture zones", url: "https://9to5mac.com/2026/12/ios-27-2-beta", content: "<p>Developers get tighter hinge-angle hysteresis plus native safe-area insets for narrow outer screens.</p>", publishedAt: now.addingTimeInterval(-3100), readingTime: 4, feed: n95Ref),
            score: 84, bucket: .mustRead, reason: "Covers iOS foldable APIs",
            heroURL: seedHero("95-4001", title: "iOS 27", c1: NSColor(srgbRed: 0.16, green: 0.48, blue: 0.72, alpha: 1), c2: NSColor(srgbRed: 0.06, green: 0.10, blue: 0.15, alpha: 1))
        )
        addEntry(
            RSSEntry(id: 4002, feedId: 9, title: "M5 Mac mini teardown reveals modular SSD board and whisper-quiet vapor chamber", url: "https://macrumors.com/2026/12/m5-mac-mini-teardown", content: "<p>Thermal headroom stays 9°C cooler under sustained Xcode archive builds compared to the prior chassis.</p>", publishedAt: now.addingTimeInterval(-6100), readingTime: 3, feed: mrRef),
            score: 74, bucket: .skim, reason: "Hardware teardown",
            heroURL: seedHero("mr-4002", title: "M5 MINI", c1: NSColor(srgbRed: 0.48, green: 0.20, blue: 0.22, alpha: 1), c2: NSColor(srgbRed: 0.12, green: 0.08, blue: 0.08, alpha: 1))
        )

        // Linus Tech Tips (YouTube Channel with AI summaries & seeded thumbnails)
        let lttRef = EntryFeedRef(id: 6, title: "Linus Tech Tips", siteURL: "https://youtube.com/@LinusTechTips", categoryTitle: "Tech & AI")
        let ytItems: [(Int, String, String, Int, String)] = [
            (5001, "I Replaced My Entire Home Rack With Silent NVMe Nodes", "dQw4w9WgXcQ", 1124, "Tests a 12-bay fanless NVMe chassis running Proxmox and ZFS. Peak draw drops from 240W to 41W while sustaining 10GbE scrubs under 32 dBA."),
            (5002, "Why Foldable Displays Are Finally Worth It in 2026", "M7lc1UVf-VE", 892, "Compares hinge dust resistance, crease visibility under overhead LEDs, and real battery endurance across three flagship foldables."),
            (5003, "We Built a Local AI Server That Costs Less Than One GPU", "aqz-KE-bpKQ", 1345, "Walks through unified memory bandwidth benchmarks on quantized 32B coding models with full power-meter cost math.")
        ]
        for (idx, yt) in ytItems.enumerated() {
            let entry = RSSEntry(
                id: yt.0, feedId: 6,
                title: yt.1,
                url: "https://www.youtube.com/watch?v=\(yt.2)",
                author: "Linus Tech Tips",
                content: "<p>\(yt.4)</p>",
                publishedAt: now.addingTimeInterval(Double(-2900 - idx * 8400)),
                readingTime: 2,
                feed: lttRef
            )
            store.youtubeSummaries[yt.2] = YouTubeSummary(
                videoId: yt.2,
                channelTitle: "Linus Tech Tips",
                durationSeconds: yt.3,
                summary: yt.4
            )
            if let thumbURL = YouTubeURLParser.thumbnailURL(videoID: yt.2) {
                let img = makeEditorialArtwork(
                    label: "LTT \(idx + 1)",
                    c1: NSColor(srgbRed: 0.85, green: 0.22, blue: 0.14, alpha: 1),
                    c2: NSColor(srgbRed: 0.14, green: 0.08, blue: 0.08, alpha: 1),
                    size: NSSize(width: 640, height: 360)
                )
                ImageDiskCache.shared.seedMemoryImage(img, for: thumbURL)
            }
            addEntry(entry, score: 85 - Double(idx * 4), bucket: .mustRead, reason: "YouTube channel you watch completely")
        }

        // HomeKit News
        let hkRef = EntryFeedRef(id: 7, title: "HomeKit News", siteURL: "https://homekitnews.com", categoryTitle: "General")
        addEntry(
            RSSEntry(id: 6001, feedId: 7, title: "Aqara ships Thread 1.4 contact sensor with two-year battery and adaptive polling", url: "https://homekitnews.com/aqara-thread-sensor", content: "<p>Full HomeKit and Matter support out of the box with instant local state triggers in Home Assistant.</p>", publishedAt: now.addingTimeInterval(-3900), readingTime: 2, feed: hkRef),
            score: 82, bucket: .mustRead, reason: "Matches your HomeKit News habit",
            heroURL: seedHero("hk-6001", title: "THREAD", c1: NSColor(srgbRed: 0.14, green: 0.56, blue: 0.34, alpha: 1), c2: NSColor(srgbRed: 0.06, green: 0.12, blue: 0.09, alpha: 1))
        )

        // For You on X (single smashed legacy post + multi-voice cluster)
        let xRef = EntryFeedRef(id: 8, title: "For You on X", siteURL: "https://x.com", categoryTitle: "Tech & AI")
        addEntry(
            RSSEntry(
                id: 7001,
                feedId: 8,
                title: "@levelsio: Finally got @buk57 @ 😂",
                url: "https://x.com/levelsio/status/2136891322493776084",
                author: "@levelsio",
                content: "Your X circle · Matches topics you save · 14 likes · 1 reposts · 3 bookmarks Finally got @buk57 @ https://fly.pieter.com 😂 https://x.com/levelsio/status/2136891322493776084/video/1 https://twitter.com/levelsio/status/2136856156303917226 https://fly.pieter.com View on X",
                publishedAt: now.addingTimeInterval(-2200),
                readingTime: 1,
                feed: xRef
            ),
            score: 87, bucket: .mustRead, reason: "Your X circle",
            heroURL: seedHero("x-7001", title: "FLY.PIETER", c1: NSColor(srgbRed: 0.14, green: 0.30, blue: 0.42, alpha: 1), c2: NSColor(srgbRed: 0.04, green: 0.07, blue: 0.11, alpha: 1))
        )
        addEntry(
            RSSEntry(
                id: 7002,
                feedId: 8,
                title: "3 voices: Open-source AI agents slash coding costs",
                url: "https://x.com/levelsio/status/2136754590418903187",
                author: "@levelsio, @garrytan, @emollick",
                content: """
                <p><em>Your X circle · Matches topics you save</em></p>
                <p><strong>Developers are migrating to smaller open models that offer much lower latency and cost than proprietary APIs.</strong></p>
                <ul>
                <li><a href="https://x.com/levelsio/status/2136754590418903187"><strong>@levelsio</strong></a>: 21 months of AI progress! https://x.com/levelsio/status/2136754590418903187/video/1 https://twitter.com/levelsio/status/2136749025026326593 <em>(914 likes · 1 reposts · 117 bookmarks)</em></li>
                <li><a href="https://x.com/garrytan/status/2136208634954789360"><strong>@garrytan</strong></a>: Moved 89 of 146 scheduled agents to open weights.

                Efficient frontier for intelligence per dollar is here. https://particle.ai/ https://x.com/garrytan/status/2136208634954789360/photo/1 <em>(458 likes · 29 reposts · 1 bookmarks)</em><br/><a href="https://particle.ai/">https://particle.ai/</a></li>
                </ul>
                """,
                publishedAt: now.addingTimeInterval(-3100),
                readingTime: 2,
                feed: xRef
            ),
            score: 91, bucket: .mustRead, reason: "Trending cluster on X"
        )

        // Dedupe cluster (The Verge 1002 + HomeKit News 6001)
        store.clusters = [
            StoryCluster(
                clusterId: "cluster-matter-15",
                primaryArticleId: 1002,
                memberIds: [1002, 6001],
                divergenceNote: "HomeKit News notes local HA trigger timing",
                reason: "Same Matter/Thread smart home update"
            )
        ]

        store.allCachedEntriesByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        store.entries = entries.sorted { $0.publishedAt > $1.publishedAt }
        store.triageScores = scores
        store.counters = FeedCounters(unreads: unreads)
        store.lastSyncDate = now
        store.followedStories = [
            FollowedStory(
                id: 1,
                title: "Matter 1.5 camera streaming & Thread 1.4 rollout",
                seedArticleId: 1002,
                trackWeb: true,
                updates: [
                    StoryUpdate(id: 10, storyId: 1, articleId: 6001, articleTitle: "Aqara ships Thread 1.4 contact sensor", articleURL: "https://homekitnews.com/aqara-thread-sensor", sourceTitle: "HomeKit News", summaryOneLine: "Aqara confirmed local HA triggers ship in firmware 1.4 without cloud relay.", isRead: false),
                    StoryUpdate(id: 11, storyId: 1, articleId: 1002, articleTitle: "Matter 1.5 adds native camera streaming", articleURL: "https://theverge.com/2026/12/matter-15-cameras", sourceTitle: "The Verge", summaryOneLine: "CSA finalized local WebRTC spec for low-latency battery doorbells.", isRead: true)
                ],
                unreadCount: 1
            ),
            FollowedStory(
                id: 2,
                title: "Sony 35mm f/1.2 GM II launch timeline",
                seedArticleId: 3001,
                trackWeb: false,
                updates: [],
                unreadCount: 0
            )
        ]
        store.watchQueries = [
            WatchQuery(id: 1, queryText: "Mercedes MB.DRIVE ASSIST PRO pricing or Early Access", sensitivity: .balanced, includeWeb: true, muted: false, hitCount: 3, unreadCount: 1),
            WatchQuery(id: 2, queryText: "Nikon Z6 III firmware film grain", sensitivity: .broad, includeWeb: false, muted: true, hitCount: 1, unreadCount: 0)
        ]
        store.watchHits = [
            WatchHit(id: 101, queryId: 2, articleId: 3002, articleTitle: "Nikon Z6 III firmware 2.1 adds custom film-grain profiles and improved eye-detect AF", articleURL: "https://nikonrumors.com/z6iii-fw21", sourceTitle: "Nikon Rumors", reasonOneLine: "Covers Nikon Z6 III firmware 2.1 adding custom film-grain profiles.", confidence: 0.92, isRead: false),
            WatchHit(id: 102, queryId: 1, articleId: 4001, articleTitle: "iOS 27.2 beta refines dual-display continuity", articleURL: "https://9to5mac.com/2026/12/ios-27-2-beta", sourceTitle: "9to5Mac", reasonOneLine: "Semantic match on driver/display software preview release notes.", confidence: 0.74, isRead: true)
        ]
        store.unreadStoryUpdatesCount = 1
        store.unreadWatchHitsCount = 1
        return store
    }

    private static func makeBadgeImage(letter: String, color: NSColor) -> NSImage {
        let size = NSSize(width: 48, height: 48)
        let image = NSImage(size: size)
        image.lockFocus()
        let path = NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 10, yRadius: 10)
        color.setFill()
        path.fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 26, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let str = NSAttributedString(string: letter, attributes: attrs)
        let textSize = str.size()
        str.draw(at: NSPoint(x: (size.width - textSize.width) / 2, y: (size.height - textSize.height) / 2))
        image.unlockFocus()
        return image
    }

    private static func makeEditorialArtwork(label: String, c1: NSColor, c2: NSColor, size: NSSize) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        let rect = NSRect(origin: .zero, size: size)
        if let grad = NSGradient(starting: c1, ending: c2) {
            grad.draw(in: rect, angle: -35)
        }
        // Subtle geometric diagonal bands for photographic texture
        NSColor.white.withAlphaComponent(0.08).setFill()
        let band1 = NSBezierPath()
        band1.move(to: NSPoint(x: size.width * 0.45, y: 0))
        band1.line(to: NSPoint(x: size.width * 0.9, y: size.height))
        band1.line(to: NSPoint(x: size.width * 1.1, y: size.height))
        band1.line(to: NSPoint(x: size.width * 0.65, y: 0))
        band1.close()
        band1.fill()

        let circleRect = NSRect(x: size.width * 0.62, y: size.height * 0.36, width: size.height * 0.46, height: size.height * 0.46)
        NSColor.white.withAlphaComponent(0.11).setFill()
        NSBezierPath(ovalIn: circleRect).fill()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: min(size.height * 0.14, 42), weight: .heavy),
            .foregroundColor: NSColor.white.withAlphaComponent(0.24)
        ]
        let str = NSAttributedString(string: label, attributes: attrs)
        str.draw(at: NSPoint(x: 20, y: size.height - str.size().height - 18))
        image.unlockFocus()
        return image
    }
}
#endif
