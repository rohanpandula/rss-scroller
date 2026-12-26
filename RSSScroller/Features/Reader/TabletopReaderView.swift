import RSSScrollerCore
import SwiftUI

/// Half-folded iPhone Duo Tabletop / Flex posture (also used in compact-height stand mode).
/// Top display sits cleanly above the horizontal crease; bottom deck offers large tactile desk controls.
struct TabletopReaderView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics

    @State private var askContext: AskTarget?
    @State private var browserURL: URL?
    @State private var followNotice: String?
    @State private var videoSeekSeconds: Int? = nil

    private struct AskTarget: Identifiable {
        let id = UUID()
        let entry: RSSEntry
        let passage: String
    }

    private var entries: [RSSEntry] {
        let source = store.activeReaderEntries.isEmpty ? store.entries : store.activeReaderEntries
        return store.collapsedEntries(from: source)
    }

    private var currentEntry: RSSEntry? {
        if let id = store.activeReaderEntryID {
            return store.allCachedEntriesByID[id] ?? entries.first(where: { $0.id == id })
        }
        return entries.first
    }

    private var currentIndex: Int {
        guard let current = currentEntry else { return 0 }
        return entries.firstIndex(where: { $0.id == current.id }) ?? 0
    }

    var body: some View {
        let gutter = CGFloat(max(20.0, metrics.hingeGutterWidth))
        VStack(spacing: 0) {
            // TOP HALF: Distraction-free viewing display above the horizontal crease
            Group {
                if let entry = currentEntry {
                    if let vid = entry.youtubeVideoID {
                        YouTubeEmbedView(videoID: vid, seekSeconds: videoSeekSeconds)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.black)
                    } else if store.activeReaderEntryID != nil {
                        if let discussion = DiscussionDetector.detect(entry: entry) {
                            DiscussionReaderView(
                                entry: entry,
                                target: discussion,
                                onTapContent: {},
                                onAskPassage: { passage in
                                    askContext = AskTarget(entry: entry, passage: passage)
                                }
                            )
                        } else {
                            ArticleDetailView(
                                entry: entry,
                                onTapContent: {},
                                onAskPassage: { passage in
                                    askContext = AskTarget(entry: entry, passage: passage)
                                }
                            )
                        }
                    } else {
                        focusedCardDisplay(entry)
                    }
                } else {
                    Text("You're all caught up")
                        .font(.headline)
                        .foregroundStyle(palette.metadata)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.background)

            // HINGE CLEARANCE GUTTER (zero interactive content across the physical fold)
            ZStack {
                palette.drawerBackground
                Rectangle()
                    .fill(palette.hairline)
                    .frame(height: 0.5)
            }
            .frame(height: gutter)

            // BOTTOM HALF: Desk-friendly tactile control deck
            if let entry = currentEntry {
                bottomControlDeck(for: entry)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(palette.drawerBackground)
            } else {
                HStack(spacing: 16) {
                    Button("Refresh Feeds") {
                        Task { await store.syncAll(triggerServerRefresh: true) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.drawerBackground)
            }
        }
        .sheet(item: $askContext) { target in
            AskArticleSheet(
                entry: target.entry,
                initialPassage: target.passage,
                onSeekVideo: target.entry.isYouTubeVideo ? { sec in videoSeekSeconds = sec } : nil
            )
            .environment(store)
            .environment(\.classicPalette, palette)
            .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(item: Binding(
            get: { browserURL.map(IdentifiableURL.init(url:)) },
            set: { browserURL = $0?.url }
        )) { wrapped in
            SafariView(url: wrapped.url, entersReaderIfAvailable: store.preferences.safariReaderMode, accentColor: palette.accent)
                .ignoresSafeArea()
        }
        .onChange(of: store.activeReaderEntryID) { _, _ in
            videoSeekSeconds = nil
        }
    }

    private func focusedCardDisplay(_ entry: RSSEntry) -> some View {
        let yt = entry.youtubeVideoID.flatMap { store.youtubeSummaries[$0] }
        return HStack(spacing: 16) {
            if let thumb = store.heroImageURL(for: entry) {
                CachedAsyncImage(url: thumb, contentMode: .fill, cornerRadius: 12)
                    .frame(width: 150, height: 112)
                    .clipped()
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.sourceTitle.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(palette.accent)
                Text(entry.title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(palette.titleUnread)
                    .lineLimit(3)
                Text(yt?.summary ?? entry.snippet)
                    .font(.system(size: 13.5))
                    .foregroundStyle(palette.snippet)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func bottomControlDeck(for entry: RSSEntry) -> some View {
        let isReading = store.activeReaderEntryID != nil
        return VStack(spacing: 12) {
            HStack {
                Text(entry.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.titleUnread)
                    .lineLimit(1)
                Spacer()
                Text("\(currentIndex + 1) / \(max(1, entries.count))")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadata)
            }

            if let followNotice {
                Text(followNotice)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }

            // Primary playback / navigation row (44pt+ HIG targets)
            HStack(spacing: 12) {
                deckButton("Prev", systemImage: "chevron.left", enabled: currentIndex > 0) {
                    step(by: -1, keepReading: isReading)
                }

                deckButton(isReading ? "List" : "Open", systemImage: isReading ? "list.bullet" : "doc.text", prominent: !isReading) {
                    if isReading {
                        store.activeReaderEntryID = nil
                    } else {
                        store.openArticle(entry, within: entries)
                    }
                }

                deckButton(entry.starred ? "Saved" : "Save", systemImage: entry.starred ? "bookmark.fill" : "bookmark", tint: entry.starred ? palette.accent : nil) {
                    store.toggleBookmark(for: entry.id)
                }

                deckButton(entry.isUnread ? "Read" : "Unread", systemImage: entry.isUnread ? "checkmark" : "circle.fill", tint: entry.isUnread ? nil : palette.accent) {
                    store.toggleReadStatus(for: entry.id)
                }

                deckButton("Next", systemImage: "chevron.right", enabled: currentIndex + 1 < entries.count) {
                    step(by: 1, keepReading: isReading)
                }
            }

            // Secondary quiet actions
            HStack(spacing: 10) {
                chipButton(entry.isYouTubeVideo ? "Ask Video" : "Ask Article", systemImage: "text.magnifyingglass") {
                    askContext = AskTarget(entry: entry, passage: "")
                }
                chipButton("Follow", systemImage: "pin") {
                    Task {
                        do {
                            try await store.followStory(from: entry, trackWeb: true)
                            followNotice = "Following story updates"
                        } catch {
                            followNotice = "Could not follow story"
                        }
                        try? await Task.sleep(for: .seconds(2))
                        followNotice = nil
                    }
                }
                if let url = URL(string: entry.url) {
                    chipButton("Website", systemImage: "safari") {
                        browserURL = url
                    }
                }
                chipButton("Triage", systemImage: "rectangle.stack") {
                    store.isShowingTriage = true
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func deckButton(
        _ title: String,
        systemImage: String,
        tint: Color? = nil,
        prominent: Bool = false,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(prominent ? .white : (tint ?? palette.titleUnread))
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(prominent ? palette.accent : palette.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                if !prominent {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.hairline, lineWidth: 0.75)
                }
            }
            .opacity(enabled ? 1.0 : 0.38)
        }
        .disabled(!enabled)
        .buttonStyle(.plain)
    }

    private func chipButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.snippet)
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(palette.elevatedBackground, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func step(by delta: Int, keepReading: Bool) {
        let targetIdx = currentIndex + delta
        guard entries.indices.contains(targetIdx) else { return }
        let next = entries[targetIdx]
        if keepReading {
            store.openArticle(next, within: entries)
        } else {
            store.activeReaderEntries = entries
            if delta > 0 && currentEntry?.isUnread == true, let cur = currentEntry {
                store.setEntriesStatus([cur.id], status: .read)
            }
            store.activeReaderEntryID = next.id
        }
        Haptics.subtleSelection()
    }
}
