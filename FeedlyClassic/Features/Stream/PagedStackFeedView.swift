import FeedlyClassicCore
import SwiftUI

/// Signature Feedly Classic 2.5D vertical card-stack pager.
/// Flick up to snap forward cleanly; flick down to peel back the prior page;
/// pull down on Page 1 to refresh; pull up past the last page to Mark All as Read.
struct PagedStackFeedView: View {
    let entries: [RSSEntry]
    let viewMode: FeedViewMode
    let density: ViewDensity
    let isTodayView: Bool
    let onRefresh: () async -> Void
    let onMarkAllRead: () -> Void
    let onOpenArticle: (RSSEntry) -> Void

    @Environment(FeedlyStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics

    @State private var currentPage: Int = 0
    @State private var dragY: CGFloat = 0
    @State private var dragLockedVertical = false
    @State private var pullThresholdFired = false

    private let refreshTrigger: CGFloat = 86
    private let markAllTrigger: CGFloat = 104

    var body: some View {
        GeometryReader { geo in
            let heroSplit = isTodayView && viewMode != .fullArticles && entries.count > 4
                ? PageChunker.splitTodayHighlights(entries: entries, maxHighlights: 3)
                : (highlights: [RSSEntry](), remainder: entries)

            let perPage = PageChunker.itemsPerPage(
                viewportHeight: max(280, geo.size.height - (heroSplit.highlights.isEmpty ? 0 : 210)),
                viewportWidth: geo.size.width,
                viewMode: viewMode,
                density: density
            )
            let pages = buildPages(
                highlights: heroSplit.highlights,
                remainder: heroSplit.remainder,
                firstPageSize: max(1, heroSplit.highlights.isEmpty ? perPage : max(1, perPage - 2)),
                regularPageSize: perPage
            )
            let safePage = min(currentPage, max(0, pages.count - 1))

            ZStack {
                palette.background

                if !pages.isEmpty {
                    // Underlying page (incoming next page when dragging up)
                    if dragY < 0 && safePage + 1 < pages.count {
                        pageSurface(
                            items: pages[safePage + 1],
                            hero: [],
                            pageIndex: safePage + 1,
                            totalPages: pages.count,
                            width: geo.size.width,
                            height: geo.size.height
                        )
                        .offset(y: geo.size.height + dragY)
                        .zIndex(2)
                    }

                    // Active current page — scales down gently in 2.5D as next page slides up over it
                    let upProgress = dragY < 0 && safePage + 1 < pages.count
                        ? min(1, abs(dragY) / max(1, geo.size.height))
                        : 0
                    let currentOffsetY: CGFloat = {
                        if dragY < 0 {
                            if safePage + 1 < pages.count { return 0 }
                            return dragY * 0.42 // rubber-band for pull-up Mark All as Read
                        } else if dragY > 0 {
                            if safePage == 0 { return dragY * 0.48 } // pull-to-refresh
                            return 0
                        }
                        return 0
                    }()

                    pageSurface(
                        items: pages[safePage],
                        hero: safePage == 0 ? heroSplit.highlights : [],
                        pageIndex: safePage,
                        totalPages: pages.count,
                        width: geo.size.width,
                        height: geo.size.height
                    )
                    .scaleEffect(1.0 - upProgress * 0.045)
                    .opacity(1.0 - upProgress * 0.28)
                    .offset(y: currentOffsetY)
                    .zIndex(1)

                    // Incoming previous page peeling back down when dragging down on page > 0
                    if dragY > 0 && safePage > 0 {
                        pageSurface(
                            items: pages[safePage - 1],
                            hero: safePage - 1 == 0 ? heroSplit.highlights : [],
                            pageIndex: safePage - 1,
                            totalPages: pages.count,
                            width: geo.size.width,
                            height: geo.size.height
                        )
                        .offset(y: -geo.size.height + dragY)
                        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
                        .zIndex(3)
                    }

                    // Pull-to-refresh indicator on page 0
                    if safePage == 0 && dragY > 12 {
                        pullToRefreshBadge(progress: min(1, dragY / refreshTrigger))
                            .frame(maxHeight: .infinity, alignment: .top)
                            .padding(.top, 16)
                            .zIndex(4)
                    }

                    // Classic pull-up to Mark All as Read circular green gauge on last page
                    if safePage == pages.count - 1 && dragY < -12 && store.preferences.pullUpToMarkAllRead && store.currentDestination != .readLater {
                        pullUpMarkAllBadge(progress: min(1, abs(dragY) / markAllTrigger))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 34)
                            .zIndex(4)
                    }

                    // Minimal page pill indicator
                    pagePill(current: safePage + 1, total: pages.count)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(.trailing, 14)
                        .padding(.bottom, 10)
                        .zIndex(5)
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(verticalPageGesture(pages: pages, safePage: safePage, height: geo.size.height))
            .onChange(of: store.currentDestination) { _, _ in
                currentPage = 0
                dragY = 0
            }
            .onChange(of: viewMode) { _, _ in
                currentPage = 0
            }
            .onChange(of: density) { _, _ in
                currentPage = 0
            }
        }
    }

    private func buildPages(
        highlights: [RSSEntry],
        remainder: [RSSEntry],
        firstPageSize: Int,
        regularPageSize: Int
    ) -> [[RSSEntry]] {
        guard !remainder.isEmpty else {
            return highlights.isEmpty ? [] : [[]]
        }
        let first = Array(remainder.prefix(firstPageSize))
        let rest = Array(remainder.dropFirst(firstPageSize))
        return [first] + PageChunker.paginate(entries: rest, pageSize: regularPageSize)
    }

    @ViewBuilder
    private func pageSurface(
        items: [RSSEntry],
        hero: [RSSEntry],
        pageIndex: Int,
        totalPages: Int,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        let isWide = width >= 680
        VStack(alignment: .leading, spacing: 0) {
            if !hero.isEmpty {
                TodayHeroCarousel(entries: hero, onTap: onOpenArticle)
            }

            if viewMode == .cards {
                let columns = isWide ? (width >= 980 ? 3 : 2) : 1
                let colSpacing: CGFloat = (metrics.formFactor == .duoUnfolded && columns == 2)
                    ? CGFloat(metrics.hingeGutterWidth)
                    : 12
                let gridColumns = Array(repeating: GridItem(.flexible(), spacing: colSpacing), count: columns)
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(items) { entry in
                        wrappedRow(entry: entry, pageItems: items, pageIndex: pageIndex)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
            } else if viewMode == .magazine && isWide {
                let magSpacing: CGFloat = (metrics.formFactor == .duoUnfolded) ? CGFloat(metrics.hingeGutterWidth) : 0
                LazyVGrid(columns: [GridItem(.flexible(), spacing: magSpacing), GridItem(.flexible(), spacing: magSpacing)], spacing: 0) {
                    ForEach(items) { entry in
                        wrappedRow(entry: entry, pageItems: items, pageIndex: pageIndex)
                    }
                }
            } else if viewMode == .fullArticles, let entry = items.first {
                ScrollView {
                    ArticleRowView(
                        entry: entry,
                        viewMode: .fullArticles,
                        density: density,
                        onOpenWebsite: {
                            if let url = URL(string: entry.url) {
                                store.directBrowserURL = url
                            }
                        }
                    )
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(items) { entry in
                        wrappedRow(entry: entry, pageItems: items, pageIndex: pageIndex)
                    }
                }
            }

            Spacer(minLength: 0)

            // Last page bottom quick-action strip for accessibility / tap alternative
            if pageIndex == totalPages - 1 && store.currentDestination != .readLater && !items.isEmpty {
                HStack {
                    Button(action: onMarkAllRead) {
                        Label("Mark All Read", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.accent)
                    }
                    Spacer()
                    if store.preferences.pullUpToMarkAllRead {
                        Text("or pull up ↑")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.metadata)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .frame(width: width, height: height, alignment: .top)
        .background(palette.background)
        .clipped()
    }

    private func wrappedRow(entry: RSSEntry, pageItems: [RSSEntry], pageIndex: Int) -> some View {
        SwipeableArticleRow(
            entry: entry,
            onTap: { onOpenArticle(entry) },
            onShortSwipeLeft: {
                performConfiguredSwipe(store.preferences.swipeLeftShort, entry: entry, pageItems: pageItems)
            },
            onLongSwipeLeft: {
                performConfiguredSwipe(store.preferences.swipeLeftLong, entry: entry, pageItems: pageItems)
            },
            onSwipeRight: {
                performConfiguredSwipe(store.preferences.swipeRight, entry: entry, pageItems: pageItems)
            },
            onMarkAboveRead: {
                markAboveAsRead(entry: entry)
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
            ArticleRowView(entry: entry, viewMode: viewMode, density: density)
        }
    }

    private func performConfiguredSwipe(_ action: SwipeActionType, entry: RSSEntry, pageItems: [RSSEntry]) {
        switch action {
        case .toggleRead:
            store.toggleReadStatus(for: entry.id)
        case .markPageRead:
            let ids = pageItems.filter(\.isUnread).map(\.id)
            store.setEntriesStatus(ids, status: .read, showUndo: true, label: "Marked page read")
        case .toggleSaveForLater:
            store.toggleBookmark(for: entry.id)
        case .none:
            break
        }
    }

    private func markAboveAsRead(entry: RSSEntry) {
        guard let idx = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let ids = entries[...idx].filter(\.isUnread).map(\.id)
        store.setEntriesStatus(ids, status: .read, showUndo: true, label: "Marked \(ids.count) above read")
    }

    private func verticalPageGesture(pages: [[RSSEntry]], safePage: Int, height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if !dragLockedVertical {
                    guard abs(dy) > abs(dx) * 1.25 else { return }
                    dragLockedVertical = true
                }
                dragY = dy

                if safePage == 0 && dy >= refreshTrigger && !pullThresholdFired {
                    Haptics.actionThreshold()
                    pullThresholdFired = true
                } else if safePage == pages.count - 1 && dy <= -markAllTrigger && store.preferences.pullUpToMarkAllRead && !pullThresholdFired {
                    Haptics.actionThreshold()
                    pullThresholdFired = true
                }
            }
            .onEnded { value in
                defer {
                    dragLockedVertical = false
                    pullThresholdFired = false
                }
                guard dragLockedVertical else {
                    dragY = 0
                    return
                }
                let dy = value.translation.height
                let projected = value.predictedEndTranslation.height

                if dy < 0 {
                    // Moving forward to next page
                    if safePage + 1 < pages.count && (dy < -height * 0.16 || projected < -height * 0.35) {
                        let passedIDs = store.preferences.autoMarkReadOnPageFlip && store.currentDestination != .readLater
                            ? PageChunker.entryIDsPassedWhenAdvancing(from: safePage, to: safePage + 1, pages: pages)
                            : []
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                            currentPage = safePage + 1
                            dragY = 0
                        }
                        Haptics.pageSnap()
                        if !passedIDs.isEmpty {
                            store.setEntriesStatus(passedIDs, status: .read, showUndo: false)
                        }
                        return
                    } else if safePage == pages.count - 1 && dy <= -markAllTrigger && store.preferences.pullUpToMarkAllRead && store.currentDestination != .readLater {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            dragY = 0
                        }
                        onMarkAllRead()
                        return
                    }
                } else if dy > 0 {
                    if safePage == 0 && dy >= refreshTrigger {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            dragY = 0
                        }
                        Task { await onRefresh() }
                        return
                    } else if safePage > 0 && (dy > height * 0.16 || projected > height * 0.35) {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                            currentPage = safePage - 1
                            dragY = 0
                        }
                        Haptics.pageSnap()
                        return
                    }
                }

                withAnimation(.spring(response: 0.26, dampingFraction: 0.9)) {
                    dragY = 0
                }
            }
    }

    private func pullToRefreshBadge(progress: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(palette.elevatedBackground)
                .frame(width: 40, height: 40)
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(palette.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 30, height: 30)
            Image(systemName: "arrow.down")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(progress >= 1 ? palette.accent : palette.snippet)
                .rotationEffect(.degrees(progress >= 1 ? 180 : 0))
        }
    }

    private func pullUpMarkAllBadge(progress: CGFloat) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(palette.accent, style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 28, height: 28)
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(progress >= 1 ? .white : palette.accent)
                    .frame(width: 24, height: 24)
                    .background(progress >= 1 ? palette.accent : Color.clear, in: Circle())
            }
            Text(progress >= 1 ? "Release to mark all read" : "Pull up to mark all read")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(progress >= 1 ? palette.accent : palette.snippet)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .classicGlassChrome(in: Capsule())
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }

    private func pagePill(current: Int, total: Int) -> some View {
        Text("\(current) / \(total)")
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(palette.badgeText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .classicGlassChrome(in: Capsule())
            .allowsHitTesting(false)
    }
}
