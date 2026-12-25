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
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        let heroSplit = isTodayView && viewMode != .fullArticles && entries.count > 4
            ? PageChunker.splitTodayHighlights(entries: entries, maxHighlights: 3)
            : (highlights: [RSSEntry](), remainder: entries)

        ScrollView {
            LazyVStack(spacing: 0) {
                if !heroSplit.highlights.isEmpty {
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
                    Button(action: onMarkAllRead) {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                            Text("Mark All as Read")
                        }
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .background(palette.accent, in: Capsule())
                    }
                    .padding(.vertical, 28)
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
