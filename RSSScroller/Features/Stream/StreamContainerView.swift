import RSSScrollerCore
import SwiftUI

struct StreamContainerView: View {
    let onToggleNavigation: () -> Void

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics
    @Environment(\.hasSystemVerticalBar) private var hasSystemVerticalBar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeViewMode: FeedViewMode {
        store.preferences.effectiveView(for: store.currentDestination)
    }

    private var headerSubtitleText: String {
        if store.isSyncing { return "Syncing feeds…" }
        let unread = store.unreadCount(for: store.currentDestination)
        if unread > 0 {
            return "\(unread) \(store.currentDestination == .readLater ? "saved" : "unread")"
        }
        return ""
    }

    var body: some View {
        @Bindable var store = store
        let useVerticalBar = hasSystemVerticalBar && metrics.formFactor == .duoCover
        let activeErrorBanner = store.errorBanner ?? (store.streamLoadFailed && !store.entries.isEmpty ? "Refresh failed. Showing cached stories." : nil)
        VStack(spacing: 0) {
            if !useVerticalBar {
                topHeader
            }

            if store.isSearchActive {
                searchBar
            }

            if let errorBanner = activeErrorBanner {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 13, weight: .semibold))
                    Text(errorBanner)
                        .font(.system(size: 12.5))
                        .lineLimit(1)
                    Spacer()
                    Button("Dismiss") { store.errorBanner = nil; store.streamLoadFailed = false }
                        .font(.system(size: 12, weight: .semibold))
                        .buttonStyle(.plain)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.88))
                .transition(ClassicMotion.bannerTransition(reduceMotion: reduceMotion))
            }

            if !useVerticalBar {
                Divider().overlay(palette.hairline)
            }

            ZStack(alignment: .bottom) {
                contentBody

                if let undo = store.undoBanner {
                    undoToast(undo)
                        .padding(.bottom, store.preferences.scrollMode == .pagedStack ? 58 : 16)
                        .transition(ClassicMotion.toastTransition(reduceMotion: reduceMotion))
                }
            }
            .animation(
                store.undoBanner != nil
                    ? ClassicMotion.enter(reduceMotion: reduceMotion)
                    : ClassicMotion.exit(reduceMotion: reduceMotion),
                value: store.undoBanner?.id
            )
        }
        .animation(
            activeErrorBanner != nil
                ? ClassicMotion.enter(reduceMotion: reduceMotion)
                : ClassicMotion.exit(reduceMotion: reduceMotion),
            value: activeErrorBanner != nil
        )
        .background(palette.background)
        #if os(iOS)
        .navigationTitle(useVerticalBar ? store.currentDestination.title : "")
        .inlineNavigationBarTitle()
        .duoNavigationSubtitle(useVerticalBar ? headerSubtitleText : "")
        .duoVerticalBarEnabled()
        .toolbar(useVerticalBar ? .visible : .hidden, for: .navigationBar)
        .toolbar(useVerticalBar ? .visible : .hidden, for: .bottomBar)
        .toolbar {
            if useVerticalBar {
                streamVerticalBarToolbar
            }
        }
        #endif
    }

    #if os(iOS)
    @ToolbarContentBuilder
    private var streamVerticalBarToolbar: some ToolbarContent {
        if store.isDrawerOpen {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 360, damping: 34)) {
                        store.isDrawerOpen = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(palette.titleUnread)
                }
                .accessibilityLabel("Close navigation menu")
            }
            .preferDuoVerticalBar()
        } else {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: onToggleNavigation) {
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(palette.titleUnread)
                }
                .accessibilityLabel("Open navigation menu")
            }
            .preferDuoVerticalBar()

            if store.currentDestination != .readLater && !store.entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        store.isShowingTriage = true
                    } label: {
                        Image(systemName: "rectangle.stack")
                            .foregroundStyle(palette.accent)
                    }
                    .accessibilityLabel("Open triage deck")
                }
                .preferDuoVerticalBar()
            }

            if store.currentDestination != .readLater {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        markReadMenuItems
                    } label: {
                        Image(systemName: "checkmark")
                            .foregroundStyle(palette.titleUnread)
                    }
                    .accessibilityLabel("Mark as read menu")
                }
                .preferDuoVerticalBar()
            }

            ToolbarItem(placement: .bottomBar) {
                Button {
                    store.toggleSearch()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(palette.titleUnread)
                }
                .accessibilityLabel(store.isSearchActive ? "Hide search" : "Search articles")
            }
            .preferDuoVerticalBar()

            ToolbarItem(placement: .bottomBar) {
                Menu {
                    overflowMenuItems
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(palette.titleUnread)
                }
                .accessibilityLabel("View options")
            }
            .preferDuoVerticalBar()
        }
    }
    #endif

    @ViewBuilder
    private var markReadMenuItems: some View {
        Button {
            triggerMarkAllRead()
        } label: {
            Label("Mark All as Read", systemImage: "checkmark.circle")
        }
        Button {
            store.requestMarkAllRead(olderThan: Date().addingTimeInterval(-24 * 3600))
        } label: {
            Label("Older than 1 Day", systemImage: "clock")
        }
        Button {
            store.requestMarkAllRead(olderThan: Date().addingTimeInterval(-7 * 24 * 3600))
        } label: {
            Label("Older than 1 Week", systemImage: "calendar")
        }
        Divider()
        Button {
            Task { await store.syncAll(triggerServerRefresh: true) }
        } label: {
            Label("Refresh All Feeds", systemImage: "arrow.clockwise")
        }
    }

    private var topHeader: some View {
        let unread = store.unreadCount(for: store.currentDestination)
        let isNarrow = metrics.formFactor == .duoCover || metrics.width < 390
        let btnW: CGFloat = isNarrow ? 36 : 44
        let btnH: CGFloat = isNarrow ? 40 : 44
        return HStack(spacing: isNarrow ? 4 : 8) {
            Button(action: onToggleNavigation) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: isNarrow ? 17 : 18, weight: .medium))
                    .foregroundStyle(palette.titleUnread)
                    .frame(width: btnW, height: btnH)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open navigation menu")

            VStack(alignment: .leading, spacing: 1) {
                Text(store.currentDestination.title)
                    .font(.system(size: isNarrow ? 16.5 : 17.5, weight: .bold))
                    .foregroundStyle(palette.titleUnread)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if unread > 0 || store.isSyncing {
                    Text(store.isSyncing ? "Syncing feeds…" : "\(unread) \(store.currentDestination == .readLater ? "saved" : "unread")")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)

            Spacer(minLength: 4)

            if store.currentDestination != .readLater && !store.entries.isEmpty {
                Button {
                    store.isShowingTriage = true
                } label: {
                    Image(systemName: "rectangle.stack")
                        .font(.system(size: isNarrow ? 15.5 : 16, weight: .medium))
                        .foregroundStyle(palette.snippet)
                        .frame(width: btnW, height: btnH)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open triage deck")
            }

            if store.currentDestination != .readLater {
                Menu {
                    markReadMenuItems
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: isNarrow ? 15.5 : 16, weight: .semibold))
                        .foregroundStyle(palette.snippet)
                        .frame(width: btnW, height: btnH)
                        .contentShape(Rectangle())
                }
                .plainMenuChrome()
                .accessibilityLabel("Mark as read menu")
            }

            overflowMenu(btnW: btnW, btnH: btnH)
        }
        .padding(.horizontal, isNarrow ? 6 : 10)
        .padding(.vertical, 4)
        .background(palette.background)
    }

    private func overflowMenu(btnW: CGFloat, btnH: CGFloat) -> some View {
        Menu {
            overflowMenuItems
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16.5, weight: .semibold))
                .foregroundStyle(palette.snippet)
                .frame(width: btnW, height: btnH)
                .contentShape(Rectangle())
        }
        .plainMenuChrome()
        .accessibilityLabel("View options")
    }

    @ViewBuilder
    private var overflowMenuItems: some View {
        Section("View Layout") {
                ForEach(FeedViewMode.allCases) { mode in
                    Button {
                        setViewMode(mode)
                    } label: {
                        HStack {
                            Label(mode.label, systemImage: mode.systemImage)
                            if activeViewMode == mode { Image(systemName: "checkmark") }
                        }
                    }
                }
            }

            Section("Reading Mode") {
                ForEach(ScrollMode.allCases) { mode in
                    Button {
                        store.preferences.scrollMode = mode
                    } label: {
                        HStack {
                            Text(mode.label)
                            if store.preferences.scrollMode == mode { Image(systemName: "checkmark") }
                        }
                    }
                }
                ForEach(ViewDensity.allCases) { density in
                    Button {
                        store.preferences.density = density
                    } label: {
                        HStack {
                            Text("\(density.label) Density")
                            if store.preferences.density == density { Image(systemName: "checkmark") }
                        }
                    }
                }
            }

            Section("Order & Filter") {
                ForEach(SortOrder.allCases) { order in
                    Button {
                        store.preferences.sortOrder = order
                    } label: {
                        HStack {
                            Text("Sort: \(order.label)")
                            if store.preferences.sortOrder == order { Image(systemName: "checkmark") }
                        }
                    }
                }
                Button {
                    store.preferences.unreadOnly.toggle()
                } label: {
                    Label(store.preferences.unreadOnly ? "Showing Unread Only" : "Showing All Articles",
                          systemImage: store.preferences.unreadOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                Button {
                    store.preferences.dedupeEnabled.toggle()
                } label: {
                    Label(store.preferences.dedupeEnabled ? "Dedupe Across Feeds: On" : "Dedupe Across Feeds: Off",
                          systemImage: store.preferences.dedupeEnabled ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                }
                Button {
                    store.preferences.groupStreamBySource.toggle()
                } label: {
                    Label(store.preferences.groupStreamBySource ? "Group by Source & Topic: On" : "Group by Source & Topic: Off",
                          systemImage: store.preferences.groupStreamBySource ? "rectangle.3.group.fill" : "rectangle.3.group")
                }
            }

            if let feedId = store.currentDestination.feedId {
                Section("This Feed") {
                    if let feed = store.feeds.first(where: { $0.id == feedId }) {
                        Button {
                            store.similarFeedsTarget = feed
                        } label: {
                            Label("Feeds Like This", systemImage: "safari.fill")
                        }
                    }
                    if store.isXFeed(feedId) {
                        Button {
                            store.isShowingXFeedTuning = true
                        } label: {
                            Label("Tune For You on X…", systemImage: "slider.horizontal.3")
                        }
                    }
                    let isDirect = store.preferences.perFeedDirectBrowser.contains(feedId)
                    Button {
                        if isDirect {
                            store.preferences.perFeedDirectBrowser.remove(feedId)
                        } else {
                            store.preferences.perFeedDirectBrowser.insert(feedId)
                        }
                    } label: {
                        Label(isDirect ? "Use Native Reader" : "Open Website Directly", systemImage: "safari")
                    }
                    if store.preferences.perFeedViewOverrides[feedId] != nil {
                        Button("Reset Feed View to Default") {
                            store.preferences.perFeedViewOverrides.removeValue(forKey: feedId)
                        }
                    }
                }
            }

            Section {
                Button {
                    store.toggleSearch()
                } label: {
                    Label(store.isSearchActive ? "Hide Search" : "Search Stream", systemImage: "magnifyingglass")
                }
                Button {
                    store.isShowingAddFeed = true
                } label: {
                    Label("Add Feed", systemImage: "plus")
                }
            }
    }

    private var searchBar: some View {
        @Bindable var store = store
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(palette.metadata)
            TextField("Search \(store.currentDestination.title)…", text: $store.searchQuery)
                .noAutocapitalization()
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onChange(of: store.searchQuery) { _, _ in
                    store.scheduleSearchReload()
                }
            if !store.searchQuery.isEmpty {
                Button {
                    store.searchQuery = ""
                    store.scheduleSearchReload()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.metadata)
                }
                .buttonStyle(.plain)
            }
            Button("Cancel") {
                store.searchQuery = ""
                store.isSearchActive = false
                Task { await store.loadStream(resetSession: true) }
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(palette.accent)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.elevatedBackground)
    }

    @ViewBuilder
    private var contentBody: some View {
        let displayEntries = store.collapsedEntries(from: store.entries)
        if store.isLoadingStream && displayEntries.isEmpty {
            DotMatrixLoader(label: "Loading stories…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if displayEntries.isEmpty && store.streamLoadFailed {
            ContentUnavailableView {
                Label("Couldn’t load stories", systemImage: "wifi.exclamationmark")
            } actions: {
                Button("Retry") { Task { await store.syncAll(triggerServerRefresh: false) } }
            }
        } else if displayEntries.isEmpty && !store.searchQuery.isEmpty {
            ContentUnavailableView.search(text: store.searchQuery)
        } else if displayEntries.isEmpty && !store.entries.isEmpty {
            ContentUnavailableView {
                Label("Stories hidden by filters", systemImage: "line.3.horizontal.decrease.circle")
            } actions: {
                Button("Show YouTube Shorts") { store.preferences.hideYouTubeShorts = false }
            }
        } else if displayEntries.isEmpty {
            AllDoneEmptyView(
                destination: store.currentDestination,
                onNextUnread: { store.selectDestination($0) },
                onShowRead: {
                    store.preferences.unreadOnly = false
                },
                onRefresh: {
                    Task { await store.syncAll(triggerServerRefresh: true) }
                }
            )
        } else if store.preferences.scrollMode == .pagedStack {
            PagedStackFeedView(
                entries: displayEntries,
                viewMode: activeViewMode,
                density: store.preferences.density,
                isTodayView: store.currentDestination == .today,
                onRefresh: { await store.syncAll(triggerServerRefresh: true) },
                onMarkAllRead: triggerMarkAllRead,
                onOpenArticle: { entry in store.openArticle(entry, within: displayEntries) }
            )
        } else {
            SmoothFeedView(
                entries: displayEntries,
                viewMode: activeViewMode,
                density: store.preferences.density,
                isTodayView: store.currentDestination == .today,
                onRefresh: { await store.syncAll(triggerServerRefresh: true) },
                onMarkAllRead: triggerMarkAllRead,
                onOpenArticle: { entry in store.openArticle(entry, within: displayEntries) }
            )
        }
    }

    private func undoToast(_ undo: UndoBannerState) -> some View {
        HStack(spacing: 14) {
            Text(undo.message)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(palette.titleUnread)
            Spacer(minLength: 8)
            Button("UNDO") {
                store.performUndo()
            }
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(palette.accent)
            .frame(minHeight: 32)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .classicGlassChrome(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(palette.isDark ? 0.35 : 0.14), radius: 12, y: 4)
        .padding(.horizontal, 16)
    }

    private func setViewMode(_ mode: FeedViewMode) {
        if let feedId = store.currentDestination.feedId {
            store.preferences.perFeedViewOverrides[feedId] = mode
        } else {
            store.preferences.defaultView = mode
        }
    }

    private func triggerMarkAllRead() {
        store.requestMarkAllRead()
    }
}
