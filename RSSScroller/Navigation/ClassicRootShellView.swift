import RSSScrollerCore
import SwiftUI

struct ClassicRootShellView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics

    @State private var isSidebarVisible = true
    @State private var forceFullScreenReader = false
    @State private var isShowingCommandPalette = false
    @State private var pendingPaletteCommandID: String? = nil

    private var bareShortcutsEnabled: Bool {
        !isShowingCommandPalette
            && !store.isSearchActive
            && store.pendingAskEntryID == nil
            && !store.isShowingAddFeed
            && !store.isShowingServerSetup
            && !store.isShowingSettings
            && !store.isShowingAlerts
            && !store.isShowingFollowing
            && !store.isShowingOrganize
            && !store.isShowingXFeedTuning
            && store.deepDiveEntry == nil
            && store.similarFeedsTarget == nil
    }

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
        .confirmationDialog(
            store.pendingMarkRead?.title ?? "",
            isPresented: Binding(
                get: { store.pendingMarkRead != nil },
                set: { if !$0 { store.pendingMarkRead = nil } }
            ),
            titleVisibility: .visible,
            presenting: store.pendingMarkRead
        ) { request in
            Button("Mark as Read", role: .destructive) { store.markAllAsRead(request) }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: store.preferences.sortOrder) { _, _ in
            store.entries = store.sortedEntries(store.entries)
            Task { await store.loadStream() }
        }
        .onChange(of: store.preferences.unreadOnly) { _, _ in
            Task { await store.loadStream() }
        }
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
        .sheet(isPresented: $isShowingCommandPalette, onDismiss: {
            if let cmd = pendingPaletteCommandID {
                pendingPaletteCommandID = nil
                CommandPaletteDispatcher.execute(cmd, on: store)
            }
        }) {
            CommandPaletteView(isPresented: $isShowingCommandPalette) { cmdID in
                pendingPaletteCommandID = cmdID
            }
            .environment(store)
            .environment(\.classicPalette, palette)
            .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .onReceive(NotificationCenter.default.publisher(for: .rssScrollerOpenCommandPalette)) { _ in
            isShowingCommandPalette = true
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

        return HStack(spacing: 0) {
            DrawerOverlayHost(
                drawerWidth: drawerWidth,
                isOpen: Binding(
                    get: { store.isDrawerOpen },
                    set: { store.isDrawerOpen = $0 }
                ),
                allowEdgeOpen: true,
                parallaxFactor: 0,
                scrimColor: palette.scrim,
                main: StreamContainerView(onToggleNavigation: {
                    withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 360, damping: 34)) {
                        store.isDrawerOpen.toggle()
                    }
                })
                .frame(width: leftWidth),
                drawer: LeftDrawerView(isSidebarMode: false)
                    .frame(width: drawerWidth)
                    .background(palette.drawerBackground.ignoresSafeArea())
            )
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
            .clipped()
        }
    }

    // MARK: - iPad 11" (Portrait 2-Col / Landscape 3-Col) & Native macOS Shell

    private var wideSplitShell: some View {
        let sidebarW = CGFloat(metrics.sidebarWidth)
        let streamW = CGFloat(metrics.leftPaneWidth)
        let showPersistentSidebar = metrics.usesThreeColumnLayout && isSidebarVisible
        let usesOverlayDrawer = !metrics.usesThreeColumnLayout
        let drawerWidth = min(296, CGFloat(metrics.width) * 0.42)

        let mainContent = HStack(spacing: 0) {
            if showPersistentSidebar {
                LeftDrawerView(isSidebarMode: true)
                    .frame(width: sidebarW)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(palette.hairline).frame(width: 0.5)
                    }
                    .transition(.move(edge: .leading))
            }

            StreamContainerView(onToggleNavigation: {
                withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 360, damping: 34)) {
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

        return Group {
            if usesOverlayDrawer {
                DrawerOverlayHost(
                    drawerWidth: drawerWidth,
                    isOpen: Binding(
                        get: { store.isDrawerOpen },
                        set: { store.isDrawerOpen = $0 }
                    ),
                    allowEdgeOpen: store.activeReaderEntryID == nil,
                    parallaxFactor: 0,
                    scrimColor: palette.scrim,
                    main: mainContent,
                    drawer: LeftDrawerView(isSidebarMode: false)
                        .frame(width: drawerWidth)
                        .background(palette.drawerBackground.ignoresSafeArea())
                )
            } else {
                mainContent
            }
        }
        .background(palette.background)
    }

    // MARK: - Compact iPhone & iPhone Duo Cover Shell

    private var compactShell: some View {
        let drawerWidth = min(CGFloat(metrics.width) * 0.82, 312)
        let streamView = StreamContainerView(onToggleNavigation: {
            withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 360, damping: 34)) {
                store.isDrawerOpen.toggle()
            }
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity)

        #if os(iOS)
        let mainView = NavigationStack {
            streamView
        }
        #else
        let mainView = streamView
        #endif

        return DrawerOverlayHost(
            drawerWidth: drawerWidth,
            isOpen: Binding(
                get: { store.isDrawerOpen },
                set: { store.isDrawerOpen = $0 }
            ),
            allowEdgeOpen: store.activeReaderEntryID == nil,
            parallaxFactor: 0.18,
            scrimColor: palette.scrim,
            main: mainView,
            drawer: LeftDrawerView(isSidebarMode: false)
                .frame(width: drawerWidth)
                .background(palette.drawerBackground.ignoresSafeArea())
        )
    }

    #if os(iOS)
    private var keyboardShortcutsHost: some View {
        Group {
            Button("") { isShowingCommandPalette.toggle() }
                .keyboardShortcut("k", modifiers: .command)
            if bareShortcutsEnabled {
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
                Button("") { store.requestMarkAllRead() }
                    .keyboardShortcut("a", modifiers: [.shift])
                Button("") { store.isShowingTriage = true }
                    .keyboardShortcut("t", modifiers: [])
                Button("") { store.isSearchActive = true }
                    .keyboardShortcut("/", modifiers: [])
                Button("") { Task { await store.syncAll(triggerServerRefresh: true) } }
                    .keyboardShortcut("r", modifiers: [])
            }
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

}

/// Isolates high-frequency drawer drag state from `ClassicRootShellView` so 120Hz left/right
/// swipes never re-evaluate the stream, pager, reader pane, or root sheet modifiers.
private struct DrawerOverlayHost<Main: View, Drawer: View>: View {
    let drawerWidth: CGFloat
    @Binding var isOpen: Bool
    let allowEdgeOpen: Bool
    let parallaxFactor: CGFloat
    let scrimColor: Color
    let main: Main
    let drawer: Drawer

    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false
    @State private var dragLockBaselineX: CGFloat = 0
    @State private var lockedAxis: Axis? = nil

    private var openProgress: CGFloat {
        let base: CGFloat = isOpen ? drawerWidth : 0
        return min(1, max(0, (base + dragOffset) / max(1, drawerWidth)))
    }

    var body: some View {
        let progress = openProgress
        ZStack(alignment: .leading) {
            main
                .offset(x: parallaxFactor > 0 ? progress * (drawerWidth * parallaxFactor) : 0)
                .overlay {
                    if progress > 0.001 {
                        scrimColor
                            .opacity(progress)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 360, damping: 34)) {
                                    isOpen = false
                                }
                            }
                    }
                }

            if !isOpen && allowEdgeOpen {
                Color.clear
                    .frame(width: 24)
                    .contentShape(Rectangle())
                    .gesture(leftEdgeOpenGesture)
            }

            HStack(spacing: 0) {
                drawer
                // Zero-offscreen-blur trailing shadow strip replacing animated .shadow(radius: 16)
                LinearGradient(
                    colors: [Color.black.opacity(0.26 * progress), Color.clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 14)
                .allowsHitTesting(false)
            }
            .offset(x: -drawerWidth + progress * drawerWidth)
            .gesture(drawerCloseGesture)
            .allowsHitTesting(isOpen || isDragging)
        }
    }

    private var leftEdgeOpenGesture: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if lockedAxis == nil {
                    if abs(dx) > abs(dy) * 1.15 {
                        lockedAxis = .horizontal
                        dragLockBaselineX = dx
                    } else if abs(dy) > abs(dx) * 1.15 {
                        lockedAxis = .vertical
                    } else {
                        return
                    }
                }
                guard lockedAxis == .horizontal else { return }
                isDragging = true
                dragOffset = max(0, min(drawerWidth, dx - dragLockBaselineX))
            }
            .onEnded { value in
                let wasHorizontal = lockedAxis == .horizontal
                let baseline = dragLockBaselineX
                lockedAxis = nil
                dragLockBaselineX = 0
                isDragging = false
                guard wasHorizontal else {
                    dragOffset = 0
                    return
                }
                let effective = value.translation.width - baseline
                let projected = value.predictedEndTranslation.width - baseline
                let shouldOpen = effective > drawerWidth * 0.28 || projected > drawerWidth * 0.52 || value.velocity.width > 550
                let remaining = max(40, shouldOpen ? (drawerWidth - max(0, dragOffset)) : max(0, dragOffset))
                let v0 = min(8.0, abs(value.velocity.width) / remaining)
                withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 360, damping: 34, initialVelocity: v0)) {
                    isOpen = shouldOpen
                    dragOffset = 0
                }
            }
    }

    private var drawerCloseGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard isOpen else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if lockedAxis == nil {
                    if abs(dx) > abs(dy) * 1.15 {
                        lockedAxis = .horizontal
                        dragLockBaselineX = dx
                    } else if abs(dy) > abs(dx) * 1.15 {
                        lockedAxis = .vertical
                    } else {
                        return
                    }
                }
                guard lockedAxis == .horizontal else { return }
                let effective = dx - dragLockBaselineX
                if effective < 0 {
                    isDragging = true
                    dragOffset = max(-drawerWidth, effective)
                }
            }
            .onEnded { value in
                let wasHorizontal = lockedAxis == .horizontal
                let baseline = dragLockBaselineX
                lockedAxis = nil
                dragLockBaselineX = 0
                isDragging = false
                guard wasHorizontal else {
                    dragOffset = 0
                    return
                }
                let effective = value.translation.width - baseline
                let projected = value.predictedEndTranslation.width - baseline
                let shouldClose = effective < -drawerWidth * 0.26 || projected < -drawerWidth * 0.52 || value.velocity.width < -550
                let remaining = max(40, shouldClose ? (drawerWidth + min(0, dragOffset)) : abs(dragOffset))
                let v0 = min(8.0, abs(value.velocity.width) / remaining)
                withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 360, damping: 34, initialVelocity: v0)) {
                    if shouldClose { isOpen = false }
                    dragOffset = 0
                }
            }
    }
}

struct IdentifiableURL: Identifiable, Hashable {
    var id: String { url.absoluteString }
    let url: URL
}
