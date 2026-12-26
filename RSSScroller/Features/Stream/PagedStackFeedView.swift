import RSSScrollerCore
import SwiftUI

/// Signature classic 2.5D vertical card-stack pager.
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

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics

    @State private var currentPage: Int = 0
    @State private var dragY: CGFloat = 0
    @State private var dragLockedVertical = false
    @State private var pullThresholdFired = false

    private let refreshTrigger: CGFloat = 86
    private let markAllTrigger: CGFloat = 104

    private struct PagedUnit {
        let entries: [RSSEntry]
        let section: PageChunker.StreamSection?
        let sectionPageIndex: Int
        let sectionPageCount: Int
        let isCappedPreview: Bool
        let magazineCover: PageChunker.MagazineCoverSplit?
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

            let chromeReserve: Double = (shouldGroupBySource ? 38.0 : 0.0) + 52.0
            let perPage = PageChunker.itemsPerPage(
                viewportHeight: max(220.0, Double(geo.size.height) - (heroSplit.highlights.isEmpty ? 0.0 : 190.0)),
                viewportWidth: Double(geo.size.width),
                viewMode: viewMode,
                density: density,
                chromeHeight: chromeReserve
            )

            let units: [PagedUnit] = {
                if shouldGroupBySource {
                    var built: [PagedUnit] = []
                    if hasMagazineCover {
                        built.append(PagedUnit(
                            entries: magazineCover.allCoverEntries,
                            section: nil,
                            sectionPageIndex: 0,
                            sectionPageCount: 1,
                            isCappedPreview: false,
                            magazineCover: magazineCover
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
                    for section in sections {
                        let chunks = PageChunker.paginate(entries: section.entries, pageSize: perPage)
                        if isTodayView, let firstChunk = chunks.first {
                            built.append(PagedUnit(
                                entries: firstChunk,
                                section: section,
                                sectionPageIndex: 0,
                                sectionPageCount: 1,
                                isCappedPreview: section.entries.count > firstChunk.count,
                                magazineCover: nil
                            ))
                        } else {
                            for (idx, chunk) in chunks.enumerated() {
                                built.append(PagedUnit(
                                    entries: chunk,
                                    section: section,
                                    sectionPageIndex: idx,
                                    sectionPageCount: chunks.count,
                                    isCappedPreview: false,
                                    magazineCover: nil
                                ))
                            }
                        }
                    }
                    return built
                } else {
                    let rawPages: [[RSSEntry]] = hasMagazineCover
                        ? [magazineCover.allCoverEntries] + PageChunker.paginate(entries: magazineCover.remainder, pageSize: perPage)
                        : buildPages(
                            highlights: heroSplit.highlights,
                            remainder: heroSplit.remainder,
                            firstPageSize: max(1, heroSplit.highlights.isEmpty ? perPage : max(1, perPage - 2)),
                            regularPageSize: perPage
                        )
                    return rawPages.enumerated().map { idx, pageEntries in
                        PagedUnit(
                            entries: pageEntries,
                            section: nil,
                            sectionPageIndex: 0,
                            sectionPageCount: 1,
                            isCappedPreview: false,
                            magazineCover: (hasMagazineCover && idx == 0) ? magazineCover : nil
                        )
                    }
                }
            }()

            let pages = units.map(\.entries)
            #if DEBUG
            let desiredPage = store.debugInitialPage ?? currentPage
            #else
            let desiredPage = currentPage
            #endif
            let safePage = min(desiredPage, max(0, units.count - 1))

            ZStack {
                palette.background

                if !units.isEmpty {
                    // Underlying page (incoming next page when dragging up)
                    if dragY < 0 && safePage + 1 < units.count {
                        let nextUnit = units[safePage + 1]
                        pageSurface(
                            unit: nextUnit,
                            hero: [],
                            pageIndex: safePage + 1,
                            totalPages: units.count,
                            width: geo.size.width,
                            height: geo.size.height
                        )
                        .offset(y: geo.size.height + dragY)
                        .zIndex(2)
                    }

                    // Active current page — scales down gently in 2.5D as next page slides up over it
                    let upProgress = dragY < 0 && safePage + 1 < units.count
                        ? min(1, abs(dragY) / max(1, geo.size.height))
                        : 0
                    let currentOffsetY: CGFloat = {
                        if dragY < 0 {
                            if safePage + 1 < units.count { return 0 }
                            return dragY * 0.42 // rubber-band for pull-up Mark All as Read
                        } else if dragY > 0 {
                            if safePage == 0 { return dragY * 0.48 } // pull-to-refresh
                            return 0
                        }
                        return 0
                    }()

                    pageSurface(
                        unit: units[safePage],
                        hero: (!hasMagazineCover && !shouldGroupBySource && safePage == 0) ? heroSplit.highlights : [],
                        pageIndex: safePage,
                        totalPages: units.count,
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
                            unit: units[safePage - 1],
                            hero: (!hasMagazineCover && !shouldGroupBySource && safePage - 1 == 0) ? heroSplit.highlights : [],
                            pageIndex: safePage - 1,
                            totalPages: units.count,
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
                    if safePage == units.count - 1 && dragY < -12 && store.preferences.pullUpToMarkAllRead && store.currentDestination != .readLater {
                        pullUpMarkAllBadge(progress: min(1, abs(dragY) / markAllTrigger))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 58)
                            .zIndex(4)
                    }

                    // Tappable compact page navigation bar
                    if units.count > 1 {
                        pageBar(current: safePage, units: units, hasCover: hasMagazineCover, grouped: shouldGroupBySource, pages: pages)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 10)
                            .zIndex(5)
                    }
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
        unit: PagedUnit,
        hero: [RSSEntry],
        pageIndex: Int,
        totalPages: Int,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        let items = unit.entries
        let isWide = width >= 680
        VStack(alignment: .leading, spacing: 0) {
            if let magazineCover = unit.magazineCover {
                MagazineCoverView(
                    cover: magazineCover,
                    availableHeight: height - (totalPages > 1 ? 54 : 12),
                    availableWidth: width,
                    totalPages: totalPages,
                    onTap: onOpenArticle,
                    onDigDeeper: { store.deepDiveEntry = $0 }
                )
            } else {
                if let section = unit.section {
                    sectionHeaderBar(
                        section: section,
                        shownCount: items.count,
                        pageIndex: unit.sectionPageIndex,
                        pageCount: unit.sectionPageCount,
                        isCappedPreview: unit.isCappedPreview
                    )
                } else if !hero.isEmpty {
                    TodayHeroCarousel(entries: hero, onTap: onOpenArticle)
                }

                let hideSource = (unit.section != nil && !(unit.section?.isTopic ?? false))
                    || store.currentDestination.feedId != nil

                if viewMode == .cards {
                    let columns = isWide ? (width >= 980 ? 3 : 2) : 1
                    let colSpacing: CGFloat = (metrics.formFactor == .duoUnfolded && columns == 2)
                        ? CGFloat(metrics.hingeGutterWidth)
                        : 12
                    let gridColumns = Array(repeating: GridItem(.flexible(), spacing: colSpacing), count: columns)
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        ForEach(items) { entry in
                            wrappedRow(entry: entry, pageItems: items, pageIndex: pageIndex, hideSourceName: hideSource)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                } else if viewMode == .magazine && isWide {
                    let magSpacing: CGFloat = (metrics.formFactor == .duoUnfolded) ? CGFloat(metrics.hingeGutterWidth) : 0
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: magSpacing), GridItem(.flexible(), spacing: magSpacing)], spacing: 0) {
                        ForEach(items) { entry in
                            wrappedRow(entry: entry, pageItems: items, pageIndex: pageIndex, hideSourceName: hideSource)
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
                            wrappedRow(entry: entry, pageItems: items, pageIndex: pageIndex, hideSourceName: hideSource)
                        }
                    }
                }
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
                .padding(.bottom, totalPages > 1 ? 50 : 12)
            }
        }
        .frame(width: width, height: height, alignment: .top)
        .background(palette.background)
        .clipped()
    }

    private func wrappedRow(entry: RSSEntry, pageItems: [RSSEntry], pageIndex: Int, hideSourceName: Bool = false) -> some View {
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
            ArticleRowView(entry: entry, viewMode: viewMode, density: density, hideSourceName: hideSourceName)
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

    private func sectionHeaderBar(
        section: PageChunker.StreamSection,
        shownCount: Int,
        pageIndex: Int,
        pageCount: Int,
        isCappedPreview: Bool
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
                .foregroundStyle(palette.accent)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.drawerBackground.opacity(0.65))
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.hairline).frame(height: 0.75)
        }
    }

    private func pageBar(current: Int, units: [PagedUnit], hasCover: Bool, grouped: Bool, pages: [[RSSEntry]]) -> some View {
        let total = units.count
        let visibleIndices: [Int] = {
            if total <= 5 { return Array(0..<total) }
            let start = max(0, min(current - 2, total - 5))
            return Array(start..<(start + 5))
        }()

        let currentLabel: String = {
            if hasCover && current == 0 { return "Cover" }
            if let sec = units[current].section { return sec.title }
            return "Page \(current + 1)"
        }()

        return HStack(spacing: 4) {
            Button {
                jumpToPage(current - 1, from: current, pages: pages)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(current > 0 ? palette.titleUnread : palette.metadata.opacity(0.4))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(current == 0)

            if grouped {
                Menu {
                    ForEach(Array(units.enumerated()), id: \.offset) { idx, u in
                        let title: String = {
                            if hasCover && idx == 0 { return "Top Stories Cover" }
                            if let sec = u.section {
                                let tag = sec.isTopic ? " (Topic)" : ""
                                let pg = u.sectionPageCount > 1 ? " · \(u.sectionPageIndex + 1)/\(u.sectionPageCount)" : ""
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
                            .frame(maxWidth: metrics.formFactor == .duoCover ? 146 : 168)
                        Text("\(current + 1)/\(total)")
                            .monospacedDigit()
                            .opacity(0.82)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: 24)
                    .background(palette.accent, in: Capsule())
                }
                .plainMenuChrome()
            } else {
                ForEach(visibleIndices, id: \.self) { idx in
                    let active = idx == current
                    let label = (hasCover && idx == 0) ? "Cover" : "\(idx + 1)"
                    Button {
                        jumpToPage(idx, from: current, pages: pages)
                    } label: {
                        Text(label)
                            .font(.system(size: 11, weight: active ? .bold : .medium))
                            .monospacedDigit()
                            .foregroundStyle(active ? .white : palette.badgeText)
                            .padding(.horizontal, active ? 9 : 6)
                            .frame(height: 24)
                            .background(active ? palette.accent : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                jumpToPage(current + 1, from: current, pages: pages)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(current + 1 < total ? palette.titleUnread : palette.metadata.opacity(0.4))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(current + 1 >= total)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .classicGlassChrome(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(palette.isDark ? 0.3 : 0.12), radius: 8, y: 2)
    }

    private func jumpToPage(_ target: Int, from current: Int, pages: [[RSSEntry]]) {
        guard target >= 0 && target < pages.count && target != current else { return }
        let passedIDs = (target > current && store.preferences.autoMarkReadOnPageFlip && store.currentDestination != .readLater)
            ? PageChunker.entryIDsPassedWhenAdvancing(from: current, to: target, pages: pages)
            : []
        withAnimation(.spring(response: 0.3, dampingFraction: 0.88)) {
            currentPage = target
            dragY = 0
        }
        Haptics.pageSnap()
        if !passedIDs.isEmpty {
            store.setEntriesStatus(passedIDs, status: .read, showUndo: false)
        }
    }
}
