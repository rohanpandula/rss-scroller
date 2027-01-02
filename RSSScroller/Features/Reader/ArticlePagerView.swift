import RSSScrollerCore
import SwiftUI

struct ArticlePagerView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.hasSystemVerticalBar) private var hasSystemVerticalBar
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedID: Int = 0
    @State private var chromeVisible: Bool = true
    @State private var showTypographyPopover: Bool = false
    @State private var askTarget: AskContext?
    @State private var deepDiveTarget: RSSEntry?
    @State private var shareTarget: RSSEntry?
    @State private var followNotice: String?
    @State private var noticeTask: Task<Void, Never>? = nil
    @State private var videoSeekSeconds: Int? = nil
    @State private var markReadTask: Task<Void, Never>? = nil
    #if os(iOS)
    @State private var swipeBackOffset: CGFloat = 0
    @State private var isSwipingBack: Bool = false
    @State private var swipeBackBaselineX: CGFloat = 0
    @State private var swipeBackThresholdFired: Bool = false
    @State private var swipeDismissTask: Task<Void, Never>? = nil
    #endif

    private struct AskContext: Identifiable {
        let id = UUID()
        let entry: RSSEntry
        let passage: String
    }

    private var entries: [RSSEntry] { store.activeReaderEntries }

    private var currentIndex: Int {
        entries.firstIndex(where: { $0.id == selectedID }) ?? 0
    }

    private var currentEntry: RSSEntry? {
        guard let raw = entries.first(where: { $0.id == selectedID }) else { return entries.first }
        return store.allCachedEntriesByID[raw.id] ?? raw
    }

    var body: some View {
        #if os(iOS)
        NavigationStack {
            pagerContent
        }
        #else
        pagerContent
        #endif
    }

    private var pagerContent: some View {
        ZStack {
            palette.background.ignoresSafeArea()

            VStack(spacing: 0) {
                if chromeVisible && !hasSystemVerticalBar { topBar }
                if let entry = currentEntry {
                    #if os(iOS)
                    GeometryReader { readerGeo in
                        let width = max(1, readerGeo.size.width)
                        let progress = min(1.0, max(0.0, swipeBackOffset / max(1, width * 0.6)))
                        ZStack(alignment: .leading) {
                            if swipeBackOffset > 2 {
                                Color.black.opacity(0.28 * (1.0 - Double(progress)))
                                    .ignoresSafeArea()
                                    .allowsHitTesting(false)
                            }

                            if swipeBackOffset > 8 {
                                HStack(spacing: ClassicSpace.xxs + 2) {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 13, weight: .bold))
                                    Text("Overview")
                                        .font(.system(size: 12.5, weight: .semibold))
                                }
                                .foregroundStyle(swipeBackOffset >= 84 ? .white : palette.titleUnread)
                                .padding(.horizontal, ClassicSpace.sm)
                                .padding(.vertical, ClassicSpace.xs)
                                .background(
                                    swipeBackOffset >= 84 ? palette.accent : palette.elevatedBackground,
                                    in: Capsule()
                                )
                                .padding(.leading, ClassicSpace.md)
                                .opacity(min(1.0, Double(swipeBackOffset) / 64.0))
                                .allowsHitTesting(false)
                            }

                            readerBody(for: entry)
                                .id(entry.id)
                                .background(palette.background)
                                .clipShape(RoundedRectangle(cornerRadius: reduceMotion ? 0 : progress * 18, style: .continuous))
                                .scaleEffect(reduceMotion ? 1.0 : 1.0 - progress * 0.03)
                                .offset(x: swipeBackOffset)
                                .shadow(color: .black.opacity(swipeBackOffset > 2 ? 0.25 : 0), radius: 12, x: -4)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .simultaneousGesture(swipeBackGesture(containerWidth: width, entryID: entry.id))
                    }
                    #else
                    readerBody(for: entry)
                        .id(entry.id)
                    #endif
                }

                if chromeVisible {
                    if let followNotice {
                        Text(followNotice)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(palette.accent, in: Capsule())
                            .padding(.bottom, 8)
                            .transition(ClassicMotion.toastTransition(reduceMotion: reduceMotion))
                    }
                    if let current = currentEntry, !hasSystemVerticalBar {
                        bottomBar(current)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        #if os(iOS)
        .navigationTitle(hasSystemVerticalBar && !entries.isEmpty ? "\(currentIndex + 1) / \(entries.count)" : "")
        .inlineNavigationBarTitle()
        .duoVerticalBarEnabled()
        .toolbar(hasSystemVerticalBar && chromeVisible ? .visible : .hidden, for: .navigationBar)
        .toolbar(hasSystemVerticalBar && chromeVisible ? .visible : .hidden, for: .bottomBar)
        .toolbar {
            if hasSystemVerticalBar, let current = currentEntry {
                readerVerticalBarToolbar(current)
            }
        }
        #endif
        .onAppear {
            selectedID = store.activeReaderEntryID ?? entries.first?.id ?? 0
            scheduleMarkRead(for: selectedID)
            #if DEBUG
            if store.debugShowShareSheet, let current = currentEntry {
                store.debugShowShareSheet = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    shareTarget = current
                }
            }
            #endif
        }
        .onDisappear {
            markReadTask?.cancel()
            markReadTask = nil
            noticeTask?.cancel()
            noticeTask = nil
            #if os(iOS)
            swipeDismissTask?.cancel()
            swipeDismissTask = nil
            #endif
            followNotice = nil
        }
        .onChange(of: store.activeReaderEntryID) { _, newID in
            if let newID, newID != selectedID {
                selectedID = newID
            }
        }
        .onChange(of: selectedID) { _, newID in
            #if os(iOS)
            swipeDismissTask?.cancel()
            swipeDismissTask = nil
            swipeBackOffset = 0
            isSwipingBack = false
            swipeBackBaselineX = 0
            swipeBackThresholdFired = false
            #endif
            guard store.activeReaderEntryID != nil, entries.contains(where: { $0.id == newID }) else { return }
            store.activeReaderEntryID = newID
            chromeVisible = true
            videoSeekSeconds = nil
            scheduleMarkRead(for: newID)
            if let idx = entries.firstIndex(where: { $0.id == newID }), idx + 1 < entries.count,
               let nextURL = store.heroImageURL(for: entries[idx + 1]) {
                ImageDiskCache.shared.prefetch(urls: [nextURL], maxConcurrent: 1)
            }
        }
        .sheet(item: $askTarget) { ctx in
            AskArticleSheet(
                entry: ctx.entry,
                initialPassage: ctx.passage,
                onSeekVideo: ctx.entry.isYouTubeVideo ? { sec in videoSeekSeconds = sec } : nil
            )
            .environment(store)
            .environment(\.classicPalette, palette)
            .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(item: $deepDiveTarget) { entry in
            SourceDeepDiveSheet(entry: entry)
                .environment(store)
                .environment(\.classicPalette, palette)
                .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .sheet(item: $shareTarget) { entry in
            SharePostSheet(
                entry: entry,
                youtubeSummary: entry.youtubeVideoID.flatMap { store.youtubeSummaries[$0] }
            ) { msg in
                showNotice(msg)
            }
            .environment(\.classicPalette, palette)
            .preferredColorScheme(palette.isDark ? .dark : .light)
        }
    }

    #if os(iOS)
    @ToolbarContentBuilder
    private func readerVerticalBarToolbar(_ entry: RSSEntry) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                store.activeReaderEntryID = nil
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .foregroundStyle(palette.titleUnread)
            }
            .accessibilityLabel("Back to feed")
        }
        .preferDuoVerticalBar()

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showTypographyPopover = true
            } label: {
                Image(systemName: "textformat.size")
                    .foregroundStyle(palette.titleUnread)
            }
            .accessibilityLabel("Typography and theme")
            .popover(isPresented: $showTypographyPopover) {
                typographyPopover
                    .popoverAdaptive()
            }
        }
        .preferDuoVerticalBar()

        ToolbarItem(placement: .bottomBar) {
            Button {
                store.toggleBookmark(for: entry.id)
            } label: {
                Image(systemName: entry.starred ? "bookmark.fill" : "bookmark")
                    .foregroundStyle(entry.starred ? palette.accent : palette.titleUnread)
            }
            .accessibilityLabel(entry.starred ? "Remove bookmark" : "Save for later")
        }
        .preferDuoVerticalBar()

        ToolbarItem(placement: .bottomBar) {
            Button {
                store.setEntriesStatus([entry.id], status: entry.isUnread ? .read : .unread)
                Haptics.subtleSelection()
            } label: {
                Image(systemName: entry.isUnread ? "circle.fill" : "circle")
                    .foregroundStyle(entry.isUnread ? palette.accent : palette.titleUnread)
            }
            .accessibilityLabel(entry.isUnread ? "Mark as read" : "Keep unread")
        }
        .preferDuoVerticalBar()

        ToolbarItem(placement: .bottomBar) {
            Button {
                askTarget = AskContext(entry: entry, passage: "")
            } label: {
                Image(systemName: "text.magnifyingglass")
                    .foregroundStyle(palette.titleUnread)
            }
            .accessibilityLabel(entry.isYouTubeVideo ? "Ask the video" : "Ask the article")
        }
        .preferDuoVerticalBar()

        if entry.isXPost || entry.isXCluster {
            ToolbarItem(placement: .bottomBar) {
                Button {
                    shareTarget = entry
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(palette.titleUnread)
                }
                .accessibilityLabel("Share or copy all text")
            }
            .preferDuoVerticalBar()
        } else if !entry.isYouTubeVideo && DiscussionDetector.detect(entry: entry) == nil {
            ToolbarItem(placement: .bottomBar) {
                Button {
                    Task { _ = await store.fetchFullContent(for: entry.id) }
                } label: {
                    Image(systemName: "doc.plaintext")
                        .foregroundStyle(palette.titleUnread)
                }
                .accessibilityLabel("Fetch full article text")
            }
            .preferDuoVerticalBar()
        }

        ToolbarItem(placement: .bottomBar) {
            Menu {
                readerMoreMenuItems(entry)
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(palette.titleUnread)
            }
            .accessibilityLabel("More article actions")
        }
        .preferDuoVerticalBar()
    }
    #endif

    @ViewBuilder
    private func readerMoreMenuItems(_ entry: RSSEntry) -> some View {
        Button {
            Task {
                do {
                    try await store.followStory(from: entry, trackWeb: true)
                    showNotice("Following story updates")
                } catch {
                    showNotice("Could not follow story")
                }
            }
        } label: {
            Label("Follow This Story", systemImage: "pin")
        }
        Divider()
        Button {
            store.overrideTriage(entryId: entry.id, bucket: .mustRead)
            showNotice("Boosted similar stories")
        } label: {
            Label("More Like This", systemImage: "hand.thumbsup")
        }
        Button {
            store.overrideTriage(entryId: entry.id, bucket: .skip)
            showNotice("Showing fewer like this")
        } label: {
            Label("Less Like This", systemImage: "hand.thumbsdown")
        }
        Divider()
        Button {
            deepDiveTarget = entry
        } label: {
            Label("Dig Deeper into \(entry.sourceTitle)", systemImage: "arrow.right.circle")
        }
        if entries.count > 1 {
            Divider()
            if currentIndex > 0 {
                Button {
                    selectedID = entries[currentIndex - 1].id
                } label: {
                    Label("Previous Story", systemImage: "chevron.up")
                }
            }
            if currentIndex + 1 < entries.count {
                Button {
                    selectedID = entries[currentIndex + 1].id
                } label: {
                    Label("Next Story", systemImage: "chevron.down")
                }
            }
        }
        Divider()
        Button {
            shareTarget = entry
        } label: {
            Label("Share / Copy All Text…", systemImage: "square.and.arrow.up")
        }
    }

    @ViewBuilder
    private func readerBody(for entry: RSSEntry) -> some View {
        if let vid = entry.youtubeVideoID {
            YouTubeReaderView(
                entry: entry,
                videoID: vid,
                externalSeekSeconds: entry.id == selectedID ? $videoSeekSeconds : nil
            ) {
                askTarget = AskContext(entry: entry, passage: "")
            }
        } else if let discussion = DiscussionDetector.detect(entry: entry) {
            DiscussionReaderView(
                entry: entry,
                target: discussion,
                onTapContent: {
                    #if os(iOS)
                    withAnimation(.easeInOut(duration: 0.2)) {
                        chromeVisible.toggle()
                    }
                    #endif
                },
                onAskPassage: { passage in
                    askTarget = AskContext(entry: entry, passage: passage)
                }
            )
        } else {
            ArticleDetailView(
                entry: entry,
                onTapContent: {
                    #if os(iOS)
                    withAnimation(.easeInOut(duration: 0.2)) {
                        chromeVisible.toggle()
                    }
                    #endif
                },
                onAskPassage: { passage in
                    askTarget = AskContext(entry: entry, passage: passage)
                }
            )
        }
    }

    private func scheduleMarkRead(for id: Int) {
        markReadTask?.cancel()
        markReadTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            if let entry = store.allCachedEntriesByID[id] ?? entries.first(where: { $0.id == id }),
               entry.isUnread {
                store.setEntriesStatus([id], status: .read, showUndo: false)
            }
        }
    }

    #if os(iOS)
    private func swipeBackGesture(containerWidth: CGFloat, entryID: Int) -> some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if !isSwipingBack {
                    if let current = currentEntry,
                       DiscussionDetector.detect(entry: current) != nil,
                       containerWidth >= 680,
                       value.startLocation.x > 56 {
                        return
                    }
                    guard dx > 0 && abs(dx) > abs(dy) * 1.4 else { return }
                    swipeDismissTask?.cancel()
                    swipeDismissTask = nil
                    isSwipingBack = true
                    swipeBackBaselineX = dx
                }
                let adjusted = max(0, dx - swipeBackBaselineX)
                swipeBackOffset = adjusted
                if adjusted >= 84 && !swipeBackThresholdFired {
                    Haptics.actionThreshold()
                    swipeBackThresholdFired = true
                } else if adjusted < 84 && swipeBackThresholdFired {
                    swipeBackThresholdFired = false
                }
            }
            .onEnded { value in
                let wasSwiping = isSwipingBack
                let adjusted = max(0, value.translation.width - swipeBackBaselineX)
                let predictedDx = value.predictedEndTranslation.width - swipeBackBaselineX
                let velocityX = value.velocity.width
                isSwipingBack = false
                swipeBackBaselineX = 0
                swipeBackThresholdFired = false

                guard wasSwiping else {
                    if swipeBackOffset != 0 {
                        withAnimation(ClassicMotion.feedback(reduceMotion: reduceMotion)) {
                            swipeBackOffset = 0
                        }
                    }
                    return
                }

                if adjusted > 84 || predictedDx > 160 || velocityX > 650 {
                    Haptics.pageSnap()
                    let exitTarget = max(containerWidth, 320)
                    let duration = reduceMotion ? 0.08 : 0.16
                    withAnimation(.easeOut(duration: duration)) {
                        swipeBackOffset = exitTarget
                    }
                    swipeDismissTask?.cancel()
                    swipeDismissTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(Int(duration * 1000)))
                        guard !Task.isCancelled, selectedID == entryID, store.activeReaderEntryID == entryID else { return }
                        store.activeReaderEntryID = nil
                        dismiss()
                    }
                } else {
                    withAnimation(ClassicMotion.feedback(reduceMotion: reduceMotion)) {
                        swipeBackOffset = 0
                    }
                }
            }
    }
    #endif

    private var topBar: some View {
        HStack {
            Button {
                store.activeReaderEntryID = nil
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(palette.titleUnread)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to feed")

            Spacer()

            if !entries.isEmpty {
                Text("\(currentIndex + 1) / \(entries.count)")
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadata)
            }

            Spacer()

            Button {
                showTypographyPopover = true
            } label: {
                Text("Aa")
                    .font(.system(size: 15.5, weight: .bold, design: .serif))
                    .foregroundStyle(palette.titleUnread)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Typography and theme")
            .popover(isPresented: $showTypographyPopover) {
                typographyPopover
                    .popoverAdaptive()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(palette.background.opacity(0.95))
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.hairline).frame(height: 0.5)
        }
    }

    private func bottomBar(_ entry: RSSEntry) -> some View {
        ClassicGlassGroup(spacing: 4) {
            HStack(spacing: 2) {
                Button {
                    store.toggleBookmark(for: entry.id)
                } label: {
                    Image(systemName: entry.starred ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 17))
                        .foregroundStyle(entry.starred ? palette.accent : palette.snippet)
                        .frame(width: ClassicLayout.controlCompact, height: ClassicLayout.controlCompact)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(entry.starred ? "Remove bookmark" : "Save for later")

                Button {
                    store.setEntriesStatus([entry.id], status: entry.isUnread ? .read : .unread)
                    Haptics.subtleSelection()
                } label: {
                    Image(systemName: entry.isUnread ? "circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(entry.isUnread ? palette.accent : palette.snippet)
                        .frame(width: ClassicLayout.controlCompact, height: ClassicLayout.controlCompact)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(entry.isUnread ? "Mark as read" : "Keep unread")

                Button {
                    askTarget = AskContext(entry: entry, passage: "")
                } label: {
                    Image(systemName: "text.magnifyingglass")
                        .font(.system(size: 17))
                        .foregroundStyle(palette.snippet)
                        .frame(width: ClassicLayout.controlCompact, height: ClassicLayout.controlCompact)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(entry.isYouTubeVideo ? "Ask the video" : "Ask the article")

                if !entry.isYouTubeVideo && !entry.isXPost && DiscussionDetector.detect(entry: entry) == nil {
                    Button {
                        Task { _ = await store.fetchFullContent(for: entry.id) }
                    } label: {
                        if store.fetchingFullTextEntryIDs.contains(entry.id) {
                            DotMatrixLoader(dotSize: 3.5, spacing: 2.5)
                                .frame(width: ClassicLayout.controlCompact, height: ClassicLayout.controlCompact)
                        } else {
                            Image(systemName: "doc.plaintext")
                                .font(.system(size: 16.5))
                                .foregroundStyle(palette.snippet)
                                .frame(width: ClassicLayout.controlCompact, height: ClassicLayout.controlCompact)
                                .contentShape(Circle())
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fetch full article text")
                }

                Menu {
                    readerMoreMenuItems(entry)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.snippet)
                        .frame(width: ClassicLayout.controlCompact, height: ClassicLayout.controlCompact)
                        .contentShape(Circle())
                }
                .plainMenuChrome()
                .accessibilityLabel("More article actions")
            }
            .padding(.horizontal, 8)
            .classicGlassChrome(in: Capsule(), interactive: true)
            .shadow(color: .black.opacity(palette.isDark ? 0.32 : 0.12), radius: 12, y: 4)
        }
        .padding(.top, 6)
        .padding(.bottom, 12)
        .padding(.horizontal, 12)
    }

    private var typographyPopover: some View {
        @Bindable var store = store
        return VStack(alignment: .leading, spacing: 14) {
            Text("Theme")
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.metadata)
            Picker("Theme", selection: $store.preferences.themeMode) {
                ForEach(ClassicThemeMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Text("Font Size (\(MagneticSliderMath.formattedPointSize(store.preferences.fontSize)))")
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.metadata)
            EditorialMagneticSlider(
                value: $store.preferences.fontSize,
                range: 13...24,
                step: 0.5,
                milestones: [14, 16, 18, 20, 22],
                label: "Font Size"
            )

            Text("Typeface")
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.metadata)
            Picker("Font", selection: $store.preferences.fontFamily) {
                ForEach(ReaderFontFamily.allCases) { family in
                    Text(family.label).tag(family)
                }
            }
            .pickerStyle(.menu)

            Text("Line Spacing")
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.metadata)
            Picker("Spacing", selection: $store.preferences.lineSpacing) {
                ForEach(LineSpacingMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding(16)
        .frame(width: 290)
    }

    private func showNotice(_ text: String) {
        noticeTask?.cancel()
        withAnimation(ClassicMotion.enter(reduceMotion: reduceMotion)) {
            followNotice = text
        }
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(ClassicMotion.exit(reduceMotion: reduceMotion)) {
                followNotice = nil
            }
        }
    }
}
