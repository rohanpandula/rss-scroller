import RSSScrollerCore
import SwiftUI

/// Embedded right-pane article & YouTube reader for unfolded iPhone Duo (aligned right of the crease)
/// and wide iPad landscape layouts. Keeps reading surfaces crisp/opaque and places Liquid Glass
/// chrome strictly on the floating bottom action pill.
struct InlineReaderPaneView: View {
    let onExpandFullScreen: () -> Void

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics

    @State private var showTypographyPopover = false
    @State private var askContext: AskTarget?
    @State private var followNotice: String?
    @State private var videoSeekSeconds: Int? = nil

    private struct AskTarget: Identifiable {
        let id = UUID()
        let entry: RSSEntry
        let passage: String
    }

    private var entries: [RSSEntry] {
        if !store.activeReaderEntries.isEmpty {
            return store.activeReaderEntries
        }
        return store.collapsedEntries(from: store.entries)
    }

    private var activeEntry: RSSEntry? {
        guard let id = store.activeReaderEntryID else { return nil }
        return store.allCachedEntriesByID[id] ?? entries.first(where: { $0.id == id })
    }

    private var currentIndex: Int? {
        guard let id = store.activeReaderEntryID else { return nil }
        return entries.firstIndex(where: { $0.id == id })
    }

    var body: some View {
        ZStack {
            palette.background

            if let entry = activeEntry {
                ZStack(alignment: .bottom) {
                    Group {
                        if let vid = entry.youtubeVideoID {
                            YouTubeReaderView(
                                entry: entry,
                                videoID: vid,
                                externalSeekSeconds: $videoSeekSeconds
                            ) {
                                askContext = AskTarget(entry: entry, passage: "")
                            }
                        } else if let discussion = DiscussionDetector.detect(entry: entry) {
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
                    }

                    VStack(spacing: 8) {
                        if let followNotice {
                            Text(followNotice)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(palette.accent, in: Capsule())
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                        floatingToolbar(for: entry)
                    }
                    .padding(.bottom, 12)
                    .padding(.horizontal, 14)
                }
                .overlay(alignment: .top) {
                    paneHeader(for: entry)
                }
                .id(entry.id)
            } else {
                emptyPlaceholder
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
        .onChange(of: store.activeReaderEntryID) { _, _ in
            videoSeekSeconds = nil
        }
    }

    private func paneHeader(for entry: RSSEntry) -> some View {
        HStack(spacing: 6) {
            if let idx = currentIndex, !entries.isEmpty {
                Text("\(idx + 1) / \(entries.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadata)
            }

            Spacer()

            Button {
                showTypographyPopover = true
            } label: {
                Text("Aa")
                    .font(.system(size: 14.5, weight: .bold, design: .serif))
                    .foregroundStyle(palette.titleUnread)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Typography and theme")
            .popover(isPresented: $showTypographyPopover) {
                ReaderTypographyPopoverView()
                    .environment(store)
                    .environment(\.classicPalette, palette)
                    .popoverAdaptive()
            }

            Button(action: onExpandFullScreen) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.snippet)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Expand reader full screen")

            Button {
                store.activeReaderEntryID = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.metadata)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Close reader pane")
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .background(palette.background.opacity(0.96))
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.hairline).frame(height: 0.5)
        }
    }

    private func floatingToolbar(for entry: RSSEntry) -> some View {
        let canPrev = (currentIndex ?? 0) > 0
        let canNext = {
            guard let idx = currentIndex else { return false }
            return idx + 1 < entries.count
        }()

        return ClassicGlassGroup(spacing: 6) {
            HStack(spacing: 2) {
                toolbarButton(systemImage: "chevron.up", label: "Previous story", enabled: canPrev) {
                    step(by: -1)
                }
                toolbarButton(systemImage: "chevron.down", label: "Next story", enabled: canNext) {
                    step(by: 1)
                }
                Divider().frame(height: 20).padding(.horizontal, 2)
                toolbarButton(
                    systemImage: entry.starred ? "bookmark.fill" : "bookmark",
                    label: entry.starred ? "Remove bookmark" : "Save for later",
                    tint: entry.starred ? palette.accent : palette.snippet
                ) {
                    store.toggleBookmark(for: entry.id)
                }
                toolbarButton(
                    systemImage: entry.isUnread ? "circle.fill" : "circle",
                    label: entry.isUnread ? "Mark read" : "Keep unread",
                    tint: entry.isUnread ? palette.accent : palette.snippet
                ) {
                    store.setEntriesStatus([entry.id], status: entry.isUnread ? .read : .unread)
                    Haptics.subtleSelection()
                }
                toolbarButton(
                    systemImage: "text.magnifyingglass",
                    label: entry.isYouTubeVideo ? "Ask the video" : "Ask the article"
                ) {
                    askContext = AskTarget(entry: entry, passage: "")
                }
                toolbarButton(systemImage: "pin", label: "Follow story") {
                    Task {
                        do {
                            try await store.followStory(from: entry, trackWeb: true)
                            withAnimation { followNotice = "Following story updates" }
                        } catch {
                            withAnimation { followNotice = "Could not follow story" }
                        }
                        try? await Task.sleep(for: .seconds(2.2))
                        withAnimation { followNotice = nil }
                    }
                }
                if !entry.isYouTubeVideo {
                    toolbarButton(
                        systemImage: store.isFetchingFullText ? "hourglass" : "doc.plaintext",
                        label: "Fetch full article"
                    ) {
                        Task { _ = await store.fetchFullContent(for: entry.id) }
                    }
                }
                Menu {
                    Button {
                        store.overrideTriage(entryId: entry.id, bucket: .mustRead)
                        Task {
                            withAnimation { followNotice = "Boosted similar stories" }
                            try? await Task.sleep(for: .seconds(2.2))
                            withAnimation { followNotice = nil }
                        }
                    } label: {
                        Label("More Like This", systemImage: "hand.thumbsup")
                    }
                    Button {
                        store.overrideTriage(entryId: entry.id, bucket: .skip)
                        Task {
                            withAnimation { followNotice = "Showing fewer like this" }
                            try? await Task.sleep(for: .seconds(2.2))
                            withAnimation { followNotice = nil }
                        }
                    } label: {
                        Label("Less Like This", systemImage: "hand.thumbsdown")
                    }
                    Divider()
                    Button {
                        store.deepDiveEntry = entry
                    } label: {
                        Label("Dig Deeper into \(entry.sourceTitle)", systemImage: "arrow.right.circle")
                    }
                } label: {
                    Image(systemName: "hand.thumbsup")
                        .font(.system(size: 15.5, weight: .medium))
                        .foregroundStyle(palette.snippet)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Tune recommendations and source")
                if let url = URL(string: entry.url) {
                    ShareLink(item: url, subject: Text(entry.title)) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(palette.snippet)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Share article")
                }
            }
            .padding(.horizontal, 6)
            .classicGlassChrome(in: Capsule(), interactive: true)
            .shadow(color: Color.black.opacity(palette.isDark ? 0.32 : 0.12), radius: 12, y: 4)
        }
    }

    private func toolbarButton(
        systemImage: String,
        label: String,
        tint: Color? = nil,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15.5, weight: .medium))
                .foregroundStyle((tint ?? palette.snippet).opacity(enabled ? 1.0 : 0.35))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func step(by delta: Int) {
        guard let idx = currentIndex else { return }
        let targetIdx = idx + delta
        guard entries.indices.contains(targetIdx) else { return }
        let next = entries[targetIdx]
        store.openArticle(next, within: entries)
        Haptics.subtleSelection()
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(palette.accentSoft)
                    .frame(width: 68, height: 68)
                Image(systemName: "book.pages")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(palette.accent)
            }
            VStack(spacing: 6) {
                Text("Select a story to read")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(palette.titleUnread)
                Text(metrics.formFactor == .duoUnfolded
                     ? "Unfolded split keeps your stream on the left and clean typography on the right of the fold."
                     : "Pick any headline from the stream to read here.")
                    .font(.system(size: 14))
                    .foregroundStyle(palette.metadata)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }

            HStack(spacing: 12) {
                if let first = store.collapsedEntries(from: store.entries).first {
                    Button {
                        let list = store.collapsedEntries(from: store.entries)
                        store.openArticle(first, within: list)
                    } label: {
                        Label("Read Top Story", systemImage: "text.alignleft")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .background(palette.accent, in: Capsule())
                    }
                }
                if !store.entries.isEmpty {
                    Button {
                        store.isShowingTriage = true
                    } label: {
                        Label("Triage", systemImage: "rectangle.stack")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .classicGlassChrome(in: Capsule(), interactive: true)
                    }
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ReaderTypographyPopoverView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 14) {
            Text("Theme")
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.metadata)
            Picker("Theme", selection: $store.preferences.themeMode) {
                ForEach(ClassicThemeMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Text("Font Size (\(Int(store.preferences.fontSize))pt)")
                .font(.caption.weight(.bold))
                .foregroundStyle(palette.metadata)
            Slider(value: $store.preferences.fontSize, in: 13...24, step: 0.5)
                .tint(palette.accent)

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
}
