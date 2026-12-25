import RSSScrollerCore
import SwiftUI

struct ClassicRootShellView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics

    @State private var drawerDragOffset: CGFloat = 0
    @State private var isDraggingDrawer = false
    @State private var isSidebarVisible = true
    @State private var forceFullScreenReader = false

    private var showsFullScreenCover: Bool {
        store.activeReaderEntryID != nil && !metrics.usesTabletopSplit && (!metrics.usesSplitReaderPane || forceFullScreenReader)
    }

    var body: some View {
        @Bindable var store = store
        ZStack(alignment: .leading) {
            if metrics.usesTabletopSplit {
                TabletopReaderView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            } else if metrics.formFactor == .duoUnfolded {
                duoUnfoldedShell
            } else if metrics.formFactor == .macDesktop || (metrics.formFactor == .padRegular && !metrics.isCompactWidth) {
                wideSplitShell
            } else {
                compactShell
            }
        }
        .background(palette.background.ignoresSafeArea())
        .platformFullScreenOrSheet(isPresented: Binding(
            get: { showsFullScreenCover },
            set: { presented in
                if !presented {
                    if forceFullScreenReader && metrics.usesSplitReaderPane {
                        forceFullScreenReader = false
                    } else {
                        store.activeReaderEntryID = nil
                        forceFullScreenReader = false
                    }
                }
            }
        )) {
            ArticlePagerView()
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .onChange(of: metrics.usesSplitReaderPane) { _, canSplit in
            if canSplit && forceFullScreenReader {
                forceFullScreenReader = false
            }
        }
        .sheet(item: Binding(
            get: { store.directBrowserURL.map(IdentifiableURL.init(url:)) },
            set: { store.directBrowserURL = $0?.url }
        )) { wrapped in
            SafariView(url: wrapped.url, entersReaderIfAvailable: store.preferences.safariReaderMode, accentColor: palette.accent)
                .ignoresSafeArea()
        }
        .sheet(isPresented: $store.isShowingServerSetup) {
            ServerSetupView()
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
                .interactiveDismissDisabled(store.accountConfig == nil && !store.isDemoMode)
        }
        .sheet(isPresented: $store.isShowingAddFeed) {
            AddFeedView()
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(isPresented: $store.isShowingOrganize) {
            OrganizeFeedsView()
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(isPresented: $store.isShowingSettings) {
            SettingsView()
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .platformFullScreenOrSheet(isPresented: $store.isShowingTriage) {
            TriageDeckView()
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(isPresented: $store.isShowingFollowing) {
            FollowedStoriesView()
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(isPresented: $store.isShowingAlerts) {
            WatchQueriesView()
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(isPresented: $store.isShowingXFeedTuning) {
            XFeedTuningSheet()
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(item: $store.deepDiveEntry) { entry in
            SourceDeepDiveSheet(entry: entry)
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(item: $store.similarFeedsTarget) { feed in
            SimilarFeedsSheet(sourceFeed: feed)
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(item: Binding<RSSEntry?>(
            get: {
                guard let id = store.pendingAskEntryID,
                      let entry = store.allCachedEntriesByID[id] ?? store.entries.first(where: { $0.id == id }) else {
                    return nil
                }
                return entry
            },
            set: { newValue in
                if newValue == nil {
                    store.pendingAskEntryID = nil
                    store.pendingAskQuestion = nil
                }
            }
        )) { entry in
            AskArticleSheet(entry: entry, initialQuestion: store.pendingAskQuestion)
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        #if os(iOS)
        .background(keyboardShortcutsHost)
        #endif
    }

    // MARK: - Unfolded iPhone Duo: Exact Fold-Aligned Book Split

    private var duoUnfoldedShell: some View {
        let leftWidth = CGFloat(metrics.leftPaneWidth)
        let gutterWidth = CGFloat(metrics.hingeGutterWidth)
        let drawerWidth = min(leftWidth * 0.88, 300)
        let openProgress = effectiveDrawerProgress(drawerWidth: drawerWidth)

        return HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                StreamContainerView(onToggleNavigation: {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        store.isDrawerOpen.toggle()
                    }
                })
                .frame(width: leftWidth)
                .overlay {
                    if openProgress > 0.001 {
                        palette.scrim
                            .opacity(openProgress)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.92)) {
                                    store.isDrawerOpen = false
                                }
                            }
                    }
                }

                if !store.isDrawerOpen {
                    Color.clear
                        .frame(width: 24)
                        .contentShape(Rectangle())
                        .gesture(leftEdgeOpenGesture(drawerWidth: drawerWidth))
                }

                LeftDrawerView(isSidebarMode: false)
                    .frame(width: drawerWidth)
                    .background(palette.drawerBackground.ignoresSafeArea())
                    .offset(x: -drawerWidth + openProgress * drawerWidth)
                    .shadow(color: .black.opacity(openProgress * 0.22), radius: 14, x: 4, y: 0)
                    .gesture(drawerCloseGesture(drawerWidth: drawerWidth))
                    .allowsHitTesting(store.isDrawerOpen || isDraggingDrawer)
            }
            .frame(width: leftWidth)
            .clipped()

            ZStack {
                palette.background
                Rectangle()
                    .fill(palette.hairline)
                    .frame(width: 0.5)
            }
            .frame(width: gutterWidth)

            InlineReaderPaneView(onExpandFullScreen: {
                forceFullScreenReader = true
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - iPad 11" (Portrait 2-Col / Landscape 3-Col) & Native macOS Shell

    private var wideSplitShell: some View {
        let sidebarW = CGFloat(metrics.sidebarWidth)
        let streamW = CGFloat(metrics.leftPaneWidth)
        let showPersistentSidebar = metrics.usesThreeColumnLayout && isSidebarVisible
        let usesOverlayDrawer = !metrics.usesThreeColumnLayout
        let drawerWidth = min(296, CGFloat(metrics.width) * 0.42)
        let openProgress = effectiveDrawerProgress(drawerWidth: drawerWidth)

        return ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                if showPersistentSidebar {
                    LeftDrawerView(isSidebarMode: true)
                        .frame(width: sidebarW)
                        .overlay(alignment: .trailing) {
                            Rectangle().fill(palette.hairline).frame(width: 0.5)
                        }
                        .transition(.move(edge: .leading))
                }

                StreamContainerView(onToggleNavigation: {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                        if metrics.usesThreeColumnLayout {
                            isSidebarVisible.toggle()
                        } else {
                            store.isDrawerOpen.toggle()
                        }
                    }
                })
                .frame(width: metrics.usesSplitReaderPane ? streamW : nil)
                .frame(maxWidth: metrics.usesSplitReaderPane ? nil : .infinity, maxHeight: .infinity)

                if metrics.usesSplitReaderPane {
                    Rectangle().fill(palette.hairline).frame(width: 0.5)
                    InlineReaderPaneView(onExpandFullScreen: {
                        forceFullScreenReader = true
                    })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            if usesOverlayDrawer && openProgress > 0.001 {
                palette.scrim
                    .opacity(openProgress)
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.92)) {
                            store.isDrawerOpen = false
                        }
                    }
            }

            if usesOverlayDrawer {
                LeftDrawerView(isSidebarMode: false)
                    .frame(width: drawerWidth)
                    .background(palette.drawerBackground.ignoresSafeArea())
                    .offset(x: -drawerWidth + openProgress * drawerWidth)
                    .shadow(color: .black.opacity(openProgress * 0.24), radius: 16, x: 4, y: 0)
                    .gesture(drawerCloseGesture(drawerWidth: drawerWidth))
                    .allowsHitTesting(store.isDrawerOpen || isDraggingDrawer)
            }
        }
        .background(palette.background)
    }

    // MARK: - Compact iPhone & iPhone Duo Cover Shell

    private var compactShell: some View {
        let drawerWidth = min(CGFloat(metrics.width) * 0.82, 312)
        let openProgress = effectiveDrawerProgress(drawerWidth: drawerWidth)

        return ZStack(alignment: .leading) {
            StreamContainerView(onToggleNavigation: {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    store.isDrawerOpen.toggle()
                }
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .offset(x: openProgress * (drawerWidth * 0.22))
            .overlay {
                if openProgress > 0.001 {
                    palette.scrim
                        .opacity(openProgress)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.92)) {
                                store.isDrawerOpen = false
                            }
                        }
                }
            }

            if !store.isDrawerOpen && store.activeReaderEntryID == nil {
                Color.clear
                    .frame(width: 24)
                    .contentShape(Rectangle())
                    .gesture(leftEdgeOpenGesture(drawerWidth: drawerWidth))
            }

            LeftDrawerView(isSidebarMode: false)
                .frame(width: drawerWidth)
                .background(palette.drawerBackground.ignoresSafeArea())
                .offset(x: -drawerWidth + openProgress * drawerWidth)
                .shadow(color: Color.black.opacity(openProgress * 0.24), radius: 16, x: 4, y: 0)
                .gesture(drawerCloseGesture(drawerWidth: drawerWidth))
                .allowsHitTesting(store.isDrawerOpen || isDraggingDrawer)
        }
        .overlay(alignment: .trailing) {
            if metrics.usesCoverQuickRail && !store.isDrawerOpen && store.activeReaderEntryID == nil {
                coverQuickActionRail
                    .padding(.trailing, 8)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    private var coverQuickActionRail: some View {
        ClassicGlassGroup(spacing: 10) {
            VStack(spacing: 10) {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        store.isDrawerOpen = true
                    }
                    Haptics.subtleSelection()
                } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.titleUnread)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Open navigation drawer")
                .classicGlassChrome(in: Circle(), interactive: true)

                if store.currentDestination != .readLater && !store.entries.isEmpty {
                    Button {
                        store.isShowingTriage = true
                        Haptics.subtleSelection()
                    } label: {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Open triage deck")
                    .classicGlassChrome(in: Circle(), interactive: true)

                    Button {
                        store.markAllAsRead()
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(palette.titleUnread)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Mark all read")
                    .classicGlassChrome(in: Circle(), interactive: true)
                }
            }
        }
    }

    #if os(iOS)
    private var keyboardShortcutsHost: some View {
        Group {
            Button("") { stepSelection(by: 1) }
                .keyboardShortcut("j", modifiers: [])
            Button("") { stepSelection(by: -1) }
                .keyboardShortcut("k", modifiers: [])
            Button("") {
                if let id = store.activeReaderEntryID { store.toggleReadStatus(for: id) }
            }
            .keyboardShortcut("m", modifiers: [])
            Button("") {
                if let id = store.activeReaderEntryID { store.toggleBookmark(for: id) }
            }
            .keyboardShortcut("s", modifiers: [])
            Button("") {
                if let id = store.activeReaderEntryID,
                   let entry = store.allCachedEntriesByID[id] ?? store.entries.first(where: { $0.id == id }),
                   let url = URL(string: entry.url) {
                    PlatformBrowser.open(url)
                }
            }
            .keyboardShortcut("v", modifiers: [])
            Button("") {
                if let id = store.activeReaderEntryID { store.openAsk(for: id) }
            }
            .keyboardShortcut("a", modifiers: [])
            Button("") { store.markAllAsRead() }
                .keyboardShortcut("a", modifiers: [.shift])
            Button("") { store.isShowingTriage = true }
                .keyboardShortcut("t", modifiers: [])
            Button("") { store.isSearchActive = true }
                .keyboardShortcut("/", modifiers: [])
            Button("") { Task { await store.syncAll(triggerServerRefresh: true) } }
                .keyboardShortcut("r", modifiers: [])
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func stepSelection(by delta: Int) {
        let list = store.collapsedEntries(from: store.entries)
        guard !list.isEmpty else { return }
        if let curID = store.activeReaderEntryID, let idx = list.firstIndex(where: { $0.id == curID }) {
            let next = idx + delta
            if list.indices.contains(next) {
                store.openArticle(list[next], within: list)
            }
        } else if let first = list.first {
            store.openArticle(first, within: list)
        }
    }
    #endif

    // MARK: - Drawer Gestures

    private func effectiveDrawerProgress(drawerWidth: CGFloat) -> CGFloat {
        let base: CGFloat = store.isDrawerOpen ? drawerWidth : 0
        let raw = base + drawerDragOffset
        return min(1, max(0, raw / max(1, drawerWidth)))
    }

    private func leftEdgeOpenGesture(drawerWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                isDraggingDrawer = true
                drawerDragOffset = max(0, min(drawerWidth, value.translation.width))
            }
            .onEnded { value in
                let shouldOpen = value.translation.width > drawerWidth * 0.3 || value.predictedEndTranslation.width > drawerWidth * 0.55
                withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
                    store.isDrawerOpen = shouldOpen
                    drawerDragOffset = 0
                    isDraggingDrawer = false
                }
            }
    }

    private func drawerCloseGesture(drawerWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard store.isDrawerOpen else { return }
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                if value.translation.width < 0 {
                    isDraggingDrawer = true
                    drawerDragOffset = max(-drawerWidth, value.translation.width)
                }
            }
            .onEnded { value in
                let shouldClose = value.translation.width < -drawerWidth * 0.28 || value.predictedEndTranslation.width < -drawerWidth * 0.55
                withAnimation(.spring(response: 0.26, dampingFraction: 0.92)) {
                    if shouldClose { store.isDrawerOpen = false }
                    drawerDragOffset = 0
                    isDraggingDrawer = false
                }
            }
    }
}

struct IdentifiableURL: Identifiable, Hashable {
    var id: String { url.absoluteString }
    let url: URL
}
