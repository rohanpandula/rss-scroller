import RSSScrollerCore
import SwiftUI

/// Signature classic 2.5D vertical card-stack pager.
/// Pagination and ranking live here while interactive drag state is isolated inside
/// `PagedStackViewport`, so 120Hz vertical swipes never re-rank or re-paginate.
struct PagedStackFeedView: View {
    let entries: [RSSEntry]
    let viewMode: FeedViewMode
    let density: ViewDensity
    let isTodayView: Bool
    let onRefresh: () async -> Void
    let onMarkAllRead: () -> Void
    let onOpenArticle: (RSSEntry) -> Void

    @Environment(ScrollerStore.self) private var store
    @Environment(\.duoLayout) private var metrics

    fileprivate struct PagedUnit {
        let entries: [RSSEntry]
        let slices: [PageChunker.SectionSlice]
        let magazineCover: PageChunker.MagazineCoverSplit?
        let adaptivePanels: [RSSEntry]?

        var primarySlice: PageChunker.SectionSlice? { slices.first }
        var isCondensed: Bool { slices.count > 1 }
    }

    var body: some View {
        GeometryReader { geo in
            let shouldGroupBySource = store.preferences.groupStreamBySource
                && (store.currentDestination == .today || store.currentDestination == .all)
                && viewMode != .fullArticles

            let magazineCover = (viewMode == .magazine && entries.count >= 5)
                ? PageChunker.buildMagazineCover(entries: entries, triageScores: store.triageScores)
                : PageChunker.MagazineCoverSplit(lead: nil, topFour: [], remainder: entries)
            let hasMagazineCover = magazineCover.hasCover

            let heroSplit = (!hasMagazineCover && !shouldGroupBySource && isTodayView && viewMode != .fullArticles && entries.count > 4)
                ? PageChunker.splitTodayHighlights(entries: entries, maxHighlights: 3)
                : (highlights: [RSSEntry](), remainder: magazineCover.remainder)

            let chromeReserve: Double = (shouldGroupBySource ? 38.0 : 0.0) + PageChunker.pagedBarChromeReserve
            let regularPerPage = PageChunker.itemsPerPage(
                viewportHeight: max(220.0, Double(geo.size.height)),
                viewportWidth: Double(geo.size.width),
                viewMode: viewMode,
                density: density,
                chromeHeight: chromeReserve
            )
            let heroFirstPageSize = heroSplit.highlights.isEmpty
                ? regularPerPage
                : PageChunker.itemsPerPage(
                    viewportHeight: max(220.0, Double(geo.size.height) - 190.0),
                    viewportWidth: Double(geo.size.width),
                    viewMode: viewMode,
                    density: density,
                    chromeHeight: chromeReserve
                )

            let units: [PagedUnit] = {
                let vw = Double(geo.size.width)
                if PageChunker.shouldUseAdaptivePanels(pageEntryCount: entries.count, viewMode: viewMode, viewportWidth: vw) {
                    return [PagedUnit(
                        entries: entries,
                        slices: [],
                        magazineCover: nil,
                        adaptivePanels: entries
                    )]
                } else if shouldGroupBySource {
                    var built: [PagedUnit] = []
                    if hasMagazineCover {
                        built.append(PagedUnit(
                            entries: magazineCover.allCoverEntries,
                            slices: [],
                            magazineCover: magazineCover,
                            adaptivePanels: nil
                        ))
                    }
                    let sections = PageChunker.groupIntoSections(
                        entries: magazineCover.remainder,
                        feeds: store.feeds,
                        categories: store.categories,
                        aggregatedTopicCategoryIDs: store.preferences.aggregatedTopicCategoryIDs,
                        triageScores: store.triageScores,
                        sortOrder: store.preferences.sortOrder
                    )
                    let packedPages = PageChunker.packSectionsIntoPages(
                        sections: sections,
                        viewportHeight: Double(geo.size.height),
                        viewportWidth: Double(geo.size.width),
                        viewMode: viewMode,
                        density: density,
                        capPerSectionToOnePage: isTodayView,
                        isCover: metrics.formFactor == .duoCover,
                        hasImage: { store.heroImageURL(for: $0) != nil }
                    )
                    for packed in packedPages {
                        let usePanels = PageChunker.shouldUseAdaptivePanels(
                            pageEntryCount: packed.entries.count,
                            viewMode: viewMode,
                            viewportWidth: vw
                        )
                        built.append(PagedUnit(
                            entries: packed.entries,
                            slices: packed.slices,
                            magazineCover: nil,
                            adaptivePanels: usePanels ? packed.entries : nil
                        ))
                    }
                    return built
                } else {
                    let rawPages: [[RSSEntry]] = hasMagazineCover
                        ? [magazineCover.allCoverEntries] + PageChunker.paginate(entries: magazineCover.remainder, pageSize: regularPerPage)
                        : buildPages(
                            highlights: heroSplit.highlights,
                            remainder: heroSplit.remainder,
                            firstPageSize: max(1, heroFirstPageSize),
                            regularPageSize: regularPerPage
                        )
                    return rawPages.enumerated().map { idx, pageEntries in
                        let isCover = hasMagazineCover && idx == 0
                        let hasHero = idx == 0 && !heroSplit.highlights.isEmpty
                        let usePanels = PageChunker.shouldUseAdaptivePanels(
                            pageEntryCount: pageEntries.count,
                            viewMode: viewMode,
                            isMagazineCover: isCover,
                            hasHeroHighlights: hasHero,
                            viewportWidth: vw
                        )
                        return PagedUnit(
                            entries: pageEntries,
                            slices: [],
                            magazineCover: isCover ? magazineCover : nil,
                            adaptivePanels: usePanels ? pageEntries : nil
                        )
                    }
                }
            }()

            PagedStackViewport(
                allEntries: entries,
                units: units,
                heroHighlights: (!hasMagazineCover && !shouldGroupBySource) ? heroSplit.highlights : [],
                hasMagazineCover: hasMagazineCover,
                shouldGroupBySource: shouldGroupBySource,
                viewMode: viewMode,
                density: density,
                size: geo.size,
                onRefresh: onRefresh,
                onMarkAllRead: onMarkAllRead,
                onOpenArticle: onOpenArticle
            )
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
}

/// Interactive 3-page window driven by a single continuous deck coordinate (`continuousPage`).
/// Pre-mounts `prev`, `current`, and `next` with monotone `zIndex = Double(idx)` and stable `.id(idx)`
/// so releasing a swipe glides the exact same view smoothly to rest with zero view-swap jump.
private struct PagedStackViewport: View {
    let allEntries: [RSSEntry]
    let units: [PagedStackFeedView.PagedUnit]
    let heroHighlights: [RSSEntry]
    let hasMagazineCover: Bool
    let shouldGroupBySource: Bool
    let viewMode: FeedViewMode
    let density: ViewDensity
    let size: CGSize
    let onRefresh: () async -> Void
    let onMarkAllRead: () -> Void
    let onOpenArticle: (RSSEntry) -> Void

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics

    @State private var currentPage: Int = 0
    @State private var dragY: CGFloat = 0
    @State private var dragAxis: Axis? = nil
    @State private var dragLockBaselineY: CGFloat = 0
    @State private var pullThresholdFired = false

    private let refreshTrigger: CGFloat = 86
    private let markAllTrigger: CGFloat = 104

    var body: some View {
        let pages = units.map(\.entries)
        #if DEBUG
        let desiredPage = store.debugInitialPage ?? currentPage
        #else
        let desiredPage = currentPage
        #endif
        let safePage = min(desiredPage, max(0, units.count - 1))
        let clampedHeight = max(1, size.height)

        let atTopBoundary = (safePage == 0 && dragY > 0)
        let atBottomBoundary = (safePage == max(0, units.count - 1) && dragY < 0)
        let effectiveDragForStack: CGFloat = (atTopBoundary || atBottomBoundary) ? 0 : dragY
        let boundaryRubberBandY: CGFloat = {
            if atTopBoundary { return dragY * 0.46 }
            if atBottomBoundary { return dragY * 0.42 }
            return 0
        }()
        let continuousPage = CGFloat(safePage) - (effectiveDragForStack / clampedHeight)

        let windowStart = max(0, safePage - 1)
        let windowEnd = min(units.count - 1, safePage + 1)
        let visibleIndices: [Int] = units.isEmpty ? [] : Array(windowStart...windowEnd)

        ZStack {
            palette.background

            if !units.isEmpty {
                ForEach(visibleIndices, id: \.self) { idx in
                    let delta = CGFloat(idx) - continuousPage
                    let isCovered = delta < 0
                    let coveredProgress = isCovered ? min(1.0, -delta) : 0
                    let offsetY: CGFloat = isCovered
                        ? 0
                        : (delta * clampedHeight) + (idx == safePage ? boundaryRubberBandY : 0)
                    let scale: CGFloat = isCovered ? (1.0 - coveredProgress * 0.045) : 1.0
                    let opacity: CGFloat = isCovered ? (1.0 - coveredProgress * 0.30) : 1.0
                    let shadowOpacity: Double = (delta > 0.002 && delta < 0.998) ? 0.28 : 0

                    pageSurface(
                        unit: units[idx],
                        hero: idx == 0 ? heroHighlights : [],
                        pageIndex: idx,
                        totalPages: units.count,
                        width: size.width,
                        height: size.height
                    )
                    .scaleEffect(scale)
                    .opacity(opacity)
                    .offset(y: offsetY)
                    .shadow(color: Color.black.opacity(shadowOpacity), radius: 14, y: -4)
                    .zIndex(Double(idx))
                    .allowsHitTesting(idx == safePage)
                    .id(idx)
                }

                // Pull-to-refresh indicator on page 0
                if safePage == 0 && dragY > 12 {
                    pullToRefreshBadge(progress: min(1, dragY / refreshTrigger))
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 16)
                        .zIndex(10_000)
                }

                // Classic pull-up to Mark All as Read circular green gauge on last page
                if safePage == units.count - 1 && dragY < -12 && store.preferences.pullUpToMarkAllRead && store.currentDestination != .readLater {
                    pullUpMarkAllBadge(progress: min(1, abs(dragY) / markAllTrigger))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 58)
                        .zIndex(10_000)
                }

                // Tappable compact page navigation bar
                if units.count > 1 {
                    pageBar(current: safePage, pages: pages)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 10)
                        .zIndex(10_001)
                }
            }
        }
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(verticalPageGesture(pages: pages, safePage: safePage, clampedHeight: clampedHeight))
        .onChange(of: store.currentDestination) { _, _ in
            currentPage = 0
            dragY = 0
            dragAxis = nil
            dragLockBaselineY = 0
        }
        .onChange(of: store.searchQuery) { _, _ in
            currentPage = 0
            dragY = 0
        }
        .onChange(of: store.preferences.sortOrder) { _, _ in
            currentPage = 0
            dragY = 0
        }
        .onChange(of: store.preferences.unreadOnly) { _, _ in
            currentPage = 0
            dragY = 0
        }
        .onChange(of: viewMode) { _, _ in
            currentPage = 0
            dragY = 0
        }
        .onChange(of: density) { _, _ in
            currentPage = 0
            dragY = 0
        }
        .task(id: safePage) {
            let prefetchIndex = safePage + 2
            guard units.indices.contains(prefetchIndex) else { return }
            let urls = units[prefetchIndex].entries.prefix(4).compactMap { store.heroImageURL(for: $0) }
            ImageDiskCache.shared.prefetch(urls: urls, maxConcurrent: 2)
        }
    }

    @ViewBuilder
    private func pageSurface(
        unit: PagedStackFeedView.PagedUnit,
        hero: [RSSEntry],
        pageIndex: Int,
        totalPages: Int,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        let items = unit.entries
        let isWide = width >= 680
        VStack(alignment: .leading, spacing: 0) {
            if let panels = unit.adaptivePanels {
                let isLastPage = pageIndex == totalPages - 1
                let hasFooter = isLastPage && store.currentDestination != .readLater
                let panelHeight = height - (totalPages > 1 ? CGFloat(PageChunker.pagedBarChromeReserve) : 4)
                let panelHeaderLabel = store.currentDestination == .today ? "TOP STORIES" : "OVERVIEW"
                AdaptiveOverviewPanelsView(
                    entries: panels,
                    availableHeight: panelHeight,
                    availableWidth: width,
                    hasFooterStrip: hasFooter,
                    headerLabel: panelHeaderLabel,
                    onTap: onOpenArticle,
                    onDigDeeper: { store.deepDiveEntry = $0 },
                    sectionSlices: unit.slices,
                    onMarkPageRead: {
                        let ids = items.filter(\.isUnread).map(\.id)
                        store.setEntriesStatus(ids, status: .read, showUndo: true, label: "Marked page read")
                    },
                    onMarkAboveRead: { markAboveAsRead(entry: $0) },
                    onFetchFullText: { entry in
                        Task {
                            _ = await store.fetchFullContent(for: entry.id)
                            onOpenArticle(entry)
                        }
                    },
                    onOpenBrowser: { entry in
                        if let url = URL(string: entry.url) {
                            if entry.isUnread { store.setEntriesStatus([entry.id], status: .read) }
                            store.directBrowserURL = url
                        }
                    }
                )
            } else if let magazineCover = unit.magazineCover {
                MagazineCoverView(
                    cover: magazineCover,
                    availableHeight: height - (totalPages > 1 ? CGFloat(PageChunker.pagedBarChromeReserve) : 12),
                    availableWidth: width,
                    totalPages: totalPages,
                    onTap: onOpenArticle,
                    onDigDeeper: { store.deepDiveEntry = $0 }
                )
            } else if !unit.slices.isEmpty {
                ForEach(Array(unit.slices.enumerated()), id: \.element.id) { sliceIdx, slice in
                    sectionHeaderBar(
                        section: slice.section,
                        shownCount: slice.entries.count,
                        pageIndex: slice.pageIndex,
                        pageCount: slice.pageCount,
                        isCappedPreview: slice.isCappedPreview,
                        isCondensed: unit.isCondensed,
                        showTopDivider: sliceIdx > 0
                    )
                    sliceEntriesView(
                        items: slice.entries,
                        pageItems: items,
                        hideSource: !slice.section.isTopic,
                        isWide: isWide,
                        width: width,
                        isCondensed: unit.isCondensed
                    )
                }
            } else {
                if !hero.isEmpty {
                    TodayHeroCarousel(entries: hero, onTap: onOpenArticle)
                }
                sliceEntriesView(
                    items: items,
                    pageItems: items,
                    hideSource: store.currentDestination.feedId != nil,
                    isWide: isWide,
                    width: width,
                    isCondensed: false
                )
            }

            Spacer(minLength: 0)

            // Last page bottom quick-action strip for accessibility / tap alternative
            if pageIndex == totalPages - 1 && store.currentDestination != .readLater && !items.isEmpty {
                HStack(spacing: 12) {
                    Button(action: onMarkAllRead) {
                        Label("Mark All Read", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                    Spacer()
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
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.titleUnread)
                        }
                        .buttonStyle(.plain)
                    } else if store.preferences.pullUpToMarkAllRead {
                        Text("or pull up ↑")
                            .font(.system(size: 11.5))
                            .foregroundStyle(palette.metadata)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, totalPages > 1 ? 62 : 12)
            }
        }
        .frame(width: width, height: height, alignment: .top)
        .background(palette.background)
        .clipped()
    }

    @ViewBuilder
    private func sliceEntriesView(
        items: [RSSEntry],
        pageItems: [RSSEntry],
        hideSource: Bool,
        isWide: Bool,
        width: CGFloat,
        isCondensed: Bool
    ) -> some View {
        if viewMode == .cards {
            let columns = isWide ? (width >= 980 ? 3 : 2) : 1
            let colSpacing: CGFloat = (metrics.formFactor == .duoUnfolded && columns == 2)
                ? CGFloat(metrics.hingeGutterWidth)
                : 12
            let gridColumns = Array(repeating: GridItem(.flexible(), spacing: colSpacing), count: columns)
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(items) { entry in
                    wrappedRow(entry: entry, pageItems: pageItems, hideSourceName: hideSource)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, isCondensed ? 8 : 0)
        } else if viewMode == .magazine && isWide {
            let magSpacing: CGFloat = (metrics.formFactor == .duoUnfolded) ? CGFloat(metrics.hingeGutterWidth) : 0
            LazyVGrid(columns: [GridItem(.flexible(), spacing: magSpacing), GridItem(.flexible(), spacing: magSpacing)], spacing: 0) {
                ForEach(items) { entry in
                    wrappedRow(entry: entry, pageItems: pageItems, hideSourceName: hideSource)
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
                    wrappedRow(entry: entry, pageItems: pageItems, hideSourceName: hideSource)
                }
            }
        }
    }

    private func wrappedRow(entry: RSSEntry, pageItems: [RSSEntry], hideSourceName: Bool = false) -> some View {
        SwipeableArticleRow(
            entry: entry,
            onTap: { onOpenArticle(entry) },
            onMarkPageRead: {
                let ids = pageItems.filter(\.isUnread).map(\.id)
                store.setEntriesStatus(ids, status: .read, showUndo: true, label: "Marked page read")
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
            ArticleRowView(entry: entry, viewMode: viewMode, density: density, hideSourceName: hideSourceName)
        }
    }

    private func markAboveAsRead(entry: RSSEntry) {
        guard let idx = allEntries.firstIndex(where: { $0.id == entry.id }) else { return }
        let ids = allEntries[...idx].filter(\.isUnread).map(\.id)
        store.setEntriesStatus(ids, status: .read, showUndo: true, label: "Marked \(ids.count) above read")
    }

    private func verticalPageGesture(pages: [[RSSEntry]], safePage: Int, clampedHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if dragAxis == nil {
                    if abs(dy) > abs(dx) * 1.15 {
                        dragAxis = .vertical
                        dragLockBaselineY = dy
                    } else if abs(dx) > abs(dy) * 1.15 {
                        dragAxis = .horizontal
                    } else {
                        return
                    }
                }
                guard dragAxis == .vertical else { return }
                let adjusted = max(-clampedHeight, min(clampedHeight, dy - dragLockBaselineY))
                dragY = adjusted

                if safePage == 0 && adjusted >= refreshTrigger && !pullThresholdFired {
                    Haptics.actionThreshold()
                    pullThresholdFired = true
                } else if safePage == pages.count - 1 && adjusted <= -markAllTrigger && store.preferences.pullUpToMarkAllRead && !pullThresholdFired {
                    Haptics.actionThreshold()
                    pullThresholdFired = true
                }
            }
            .onEnded { value in
                let wasVertical = dragAxis == .vertical
                let baseline = dragLockBaselineY
                defer {
                    dragAxis = nil
                    dragLockBaselineY = 0
                    pullThresholdFired = false
                }
                guard wasVertical else {
                    if dragY != 0 {
                        withAnimation(.spring(duration: 0.28, bounce: 0.05)) {
                            dragY = 0
                        }
                    }
                    return
                }
                let effectiveDy = value.translation.height - baseline
                let projected = value.predictedEndTranslation.height - baseline
                let velocityY = value.velocity.height

                if effectiveDy < 0 {
                    // Moving forward to next page
                    if safePage + 1 < pages.count && (effectiveDy < -clampedHeight * 0.14 || projected < -clampedHeight * 0.30 || velocityY < -650) {
                        let passedIDs = store.preferences.autoMarkReadOnPageFlip && store.currentDestination != .readLater
                            ? PageChunker.entryIDsPassedWhenAdvancing(from: safePage, to: safePage + 1, pages: pages)
                            : []
                        let remaining = max(60, clampedHeight - abs(effectiveDy))
                        let initialVelocity = min(8.0, abs(velocityY) / remaining)
                        withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 320, damping: 32, initialVelocity: initialVelocity)) {
                            currentPage = safePage + 1
                            dragY = 0
                        }
                        Haptics.pageSnap()
                        if !passedIDs.isEmpty {
                            store.setEntriesStatus(passedIDs, status: .read, showUndo: false)
                        }
                        return
                    } else if safePage == pages.count - 1 && effectiveDy <= -markAllTrigger && store.preferences.pullUpToMarkAllRead && store.currentDestination != .readLater {
                        withAnimation(.spring(duration: 0.28, bounce: 0.05)) {
                            dragY = 0
                        }
                        onMarkAllRead()
                        return
                    }
                } else if effectiveDy > 0 {
                    if safePage == 0 && effectiveDy >= refreshTrigger {
                        withAnimation(.spring(duration: 0.28, bounce: 0.05)) {
                            dragY = 0
                        }
                        Task { await onRefresh() }
                        return
                    } else if safePage > 0 && (effectiveDy > clampedHeight * 0.14 || projected > clampedHeight * 0.30 || velocityY > 650) {
                        let remaining = max(60, clampedHeight - abs(effectiveDy))
                        let initialVelocity = min(8.0, abs(velocityY) / remaining)
                        withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 320, damping: 32, initialVelocity: initialVelocity)) {
                            currentPage = safePage - 1
                            dragY = 0
                        }
                        Haptics.pageSnap()
                        return
                    }
                }

                withAnimation(.spring(duration: 0.28, bounce: 0.05)) {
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

    private func sectionHeaderBar(
        section: PageChunker.StreamSection,
        shownCount: Int,
        pageIndex: Int,
        pageCount: Int,
        isCappedPreview: Bool,
        isCondensed: Bool = false,
        showTopDivider: Bool = false
    ) -> some View {
        HStack(spacing: 7) {
            if section.isTopic {
                Image(systemName: "rectangle.3.group.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.accent)
            } else if let fid = section.leadFeedId {
                FeedFaviconView(feedId: fid, fallbackTitle: section.title, size: 15)
            }
            Text(section.title.uppercased())
                .font(.system(size: 11.5, weight: .heavy))
                .tracking(0.5)
                .foregroundStyle(palette.titleUnread)
                .lineLimit(1)
            if section.isTopic {
                Text("TOPIC")
                    .font(.system(size: 8.5, weight: .heavy))
                    .tracking(0.4)
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(palette.accentSoft, in: Capsule())
            }
            if isCappedPreview {
                Text("Top \(shownCount)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadata)
            } else {
                Text("\(section.entries.count)")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadata)
                if pageCount > 1 {
                    Text("· \(pageIndex + 1)/\(pageCount)")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                }
            }
            Spacer(minLength: 4)
            Button {
                store.selectDestination(section.destination)
            } label: {
                HStack(spacing: 3) {
                    Text(isCappedPreview ? "All \(section.entries.count)" : "Open")
                    Image(systemName: "arrow.right")
                }
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(palette.accent)
                .classicHitSlop(minWidth: 44, minHeight: 36, alignment: .trailing)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isCondensed ? 6 : 8)
        .background(palette.drawerBackground.opacity(0.65))
        .overlay(alignment: .top) {
            if showTopDivider {
                Rectangle().fill(palette.hairline).frame(height: 0.5)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.hairline).frame(height: 0.75)
        }
    }

    private func pageBar(current: Int, pages: [[RSSEntry]]) -> some View {
        let total = units.count
        let visibleIndices: [Int] = {
            if total <= 5 { return Array(0..<total) }
            let start = max(0, min(current - 2, total - 5))
            return Array(start..<(start + 5))
        }()

        let currentLabel: String = {
            if hasMagazineCover && current == 0 { return "Cover" }
            let u = units[current]
            if u.slices.count > 1 {
                let first = u.slices[0].section.title
                if u.slices.count == 2 {
                    let combined = "\(first) + \(u.slices[1].section.title)"
                    return combined.count <= 22 ? combined : "\(first) + 1"
                }
                return "\(first) + \(u.slices.count - 1) more"
            }
            if let slice = u.primarySlice { return slice.section.title }
            return "Page \(current + 1)"
        }()

        let useCompactPageMenu = shouldGroupBySource || metrics.formFactor == .duoCover || size.width < 390

        return HStack(spacing: 4) {
            Button {
                jumpToPage(current - 1, from: current, pages: pages)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(current > 0 ? palette.titleUnread : palette.metadata.opacity(0.4))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(current == 0)
            .accessibilityLabel("Previous page")

            if useCompactPageMenu {
                Menu {
                    ForEach(Array(units.enumerated()), id: \.offset) { idx, u in
                        let title: String = {
                            if hasMagazineCover && idx == 0 { return "Top Stories Cover" }
                            if u.slices.count > 1 {
                                let names = u.slices.map(\.section.title).joined(separator: " · ")
                                return "\(names) (\(u.entries.count))"
                            }
                            if let slice = u.primarySlice {
                                let sec = slice.section
                                let tag = sec.isTopic ? " (Topic)" : ""
                                let pg = slice.pageCount > 1 ? " · \(slice.pageIndex + 1)/\(slice.pageCount)" : ""
                                return "\(sec.title)\(tag)\(pg)"
                            }
                            return "Page \(idx + 1)"
                        }()
                        Button {
                            jumpToPage(idx, from: current, pages: pages)
                        } label: {
                            HStack {
                                Text(title)
                                if idx == current { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(currentLabel)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: metrics.formFactor == .duoCover ? 140 : 168)
                        Text("\(current + 1)/\(total)")
                            .monospacedDigit()
                            .opacity(0.82)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(palette.accent, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .plainMenuChrome()
            } else {
                ForEach(visibleIndices, id: \.self) { idx in
                    let active = idx == current
                    let label = (hasMagazineCover && idx == 0) ? "Cover" : "\(idx + 1)"
                    Button {
                        jumpToPage(idx, from: current, pages: pages)
                    } label: {
                        Text(label)
                            .font(.system(size: 11, weight: active ? .bold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(active ? .white : palette.badgeText)
                            .padding(.horizontal, active ? 10 : 7)
                            .frame(height: 28)
                            .background(active ? palette.accent : Color.clear, in: Capsule())
                            .frame(minWidth: 36, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                jumpToPage(current + 1, from: current, pages: pages)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(current + 1 < total ? palette.titleUnread : palette.metadata.opacity(0.4))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(current + 1 >= total)
            .accessibilityLabel("Next page")
        }
        .padding(.horizontal, 4)
        .frame(height: 44)
        .classicGlassChrome(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(palette.isDark ? 0.3 : 0.12), radius: 8, y: 2)
    }

    private func jumpToPage(_ target: Int, from current: Int, pages: [[RSSEntry]]) {
        guard target >= 0 && target < pages.count && target != current else { return }
        let passedIDs = (target > current && store.preferences.autoMarkReadOnPageFlip && store.currentDestination != .readLater)
            ? PageChunker.entryIDsPassedWhenAdvancing(from: current, to: target, pages: pages)
            : []
        withAnimation(.spring(duration: 0.34, bounce: 0.05)) {
            currentPage = target
            dragY = 0
        }
        Haptics.pageSnap()
        if !passedIDs.isEmpty {
            store.setEntriesStatus(passedIDs, status: .read, showUndo: false)
        }
    }
}
