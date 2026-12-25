import RSSScrollerCore
import SwiftUI

struct SmoothFeedView: View {
    let entries: [RSSEntry]
    let viewMode: FeedViewMode
    let density: ViewDensity
    let isTodayView: Bool
    let onRefresh: () async -> Void
    let onMarkAllRead: () -> Void
    let onOpenArticle: (RSSEntry) -> Void

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        let magazineCover = (viewMode == .magazine && entries.count >= 5)
            ? PageChunker.buildMagazineCover(entries: entries, triageScores: store.triageScores)
            : PageChunker.MagazineCoverSplit(lead: nil, topFour: [], remainder: entries)
        let hasMagazineCover = magazineCover.hasCover

        let heroSplit = (!hasMagazineCover && isTodayView && viewMode != .fullArticles && entries.count > 4)
            ? PageChunker.splitTodayHighlights(entries: entries, maxHighlights: 3)
            : (highlights: [RSSEntry](), remainder: magazineCover.remainder)

        ScrollView {
            LazyVStack(spacing: 0) {
                if hasMagazineCover {
                    MagazineCoverView(
                        cover: magazineCover,
                        availableHeight: nil,
                        availableWidth: metrics.usesSplitReaderPane ? CGFloat(metrics.leftPaneWidth) : CGFloat(metrics.width),
                        totalPages: 1,
                        onTap: onOpenArticle,
                        onDigDeeper: { store.deepDiveEntry = $0 }
                    )
                } else if !heroSplit.highlights.isEmpty {
                    TodayHeroCarousel(entries: heroSplit.highlights, onTap: onOpenArticle)
                }

                if viewMode == .cards {
                    let cols = horizontalSizeClass == .regular
                        ? [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
                        : [GridItem(.flexible())]
                    LazyVGrid(columns: cols, spacing: 14) {
                        ForEach(heroSplit.remainder) { entry in
                            row(entry)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                } else {
                    ForEach(heroSplit.remainder) { entry in
                        row(entry)
                            .onDisappear {
                                if store.preferences.autoMarkReadOnScroll && entry.isUnread && store.currentDestination != .readLater {
                                    store.setEntriesStatus([entry.id], status: .read, showUndo: false)
                                }
                            }
                    }
                }

                if store.currentDestination != .readLater && !entries.isEmpty {
                    HStack(spacing: 12) {
                        Button(action: onMarkAllRead) {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                Text("Mark All as Read")
                            }
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .background(palette.accent, in: Capsule())
                        }
                        if let nextDest = store.nextUnreadDestination() {
                            Button {
                                store.selectDestination(nextDest)
                                Haptics.pageSnap()
                            } label: {
                                HStack(spacing: 4) {
                                    Text("Next: \(nextDest.title)")
                                        .lineLimit(1)
                                    Image(systemName: "arrow.right")
                                }
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .overlay {
                                    Capsule().stroke(palette.accent.opacity(0.45), lineWidth: 1)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 28)
                    .padding(.horizontal, 14)
                }
            }
        }
        .background(palette.background)
        .refreshable {
            await onRefresh()
        }
    }

    private func row(_ entry: RSSEntry) -> some View {
        SwipeableArticleRow(
            entry: entry,
            onTap: { onOpenArticle(entry) },
            onShortSwipeLeft: { store.toggleReadStatus(for: entry.id) },
            onLongSwipeLeft: {
                guard let idx = entries.firstIndex(where: { $0.id == entry.id }) else { return }
                let ids = entries[...idx].filter(\.isUnread).map(\.id)
                store.setEntriesStatus(ids, status: .read, showUndo: true, label: "Marked \(ids.count) read")
            },
            onSwipeRight: { store.toggleBookmark(for: entry.id) },
            onMarkAboveRead: {
                guard let idx = entries.firstIndex(where: { $0.id == entry.id }) else { return }
                let ids = entries[...idx].filter(\.isUnread).map(\.id)
                store.setEntriesStatus(ids, status: .read, showUndo: true, label: "Marked \(ids.count) above read")
            },
            onFetchFullText: {
                Task {
                    _ = await store.fetchFullContent(for: entry.id)
                    onOpenArticle(entry)
                }
            },
            onOpenBrowser: {
                if let url = URL(string: entry.url) {
                    if entry.isUnread { store.setEntriesStatus([entry.id], status: .read) }
                    store.directBrowserURL = url
                }
            }
        ) {
            ArticleRowView(
                entry: entry,
                viewMode: viewMode,
                density: density,
                onOpenWebsite: {
                    if let url = URL(string: entry.url) {
                        store.directBrowserURL = url
                    }
                }
            )
        }
    }
}
