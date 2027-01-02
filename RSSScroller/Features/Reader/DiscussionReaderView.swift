import RSSScrollerCore
import SwiftUI
import WebKit

/// Comments-first reader for Hacker News and Reddit stories.
/// Displays comments immediately beneath a compact Article banner & switcher so you can
/// read the discussion first and jump into the linked article anytime.
struct DiscussionReaderView: View {
    let entry: RSSEntry
    let target: DiscussionTarget
    let onTapContent: () -> Void
    var onAskPassage: ((String) -> Void)? = nil

    private enum Mode: String, CaseIterable, Identifiable {
        case comments
        case split
        case article
        var id: String { rawValue }
    }

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics
    @Environment(\.hasSystemVerticalBar) private var hasSystemVerticalBar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("rss_scroller_discussion_wide_mode") private var preferredWideModeRaw: String = Mode.split.rawValue

    @State private var mode: Mode = .comments
    @State private var thread: DiscussionThread?
    @State private var threadKey: String = ""
    @State private var isLoading = false
    @State private var collapsedCommentIDs: Set<String> = []
    @State private var isSelfPostCollapsed = false
    @State private var browserURL: URL?
    @State private var openedAt = Date()
    @State private var maxScrollDepth: Double = 0
    @State private var didClickLink = false

    private var resolvedArticleURL: URL? {
        if let u = target.articleURL { return u }
        if let raw = thread?.articleURL, !raw.isEmpty, let u = URL(string: raw) {
            let lower = raw.lowercased()
            if !lower.contains("news.ycombinator.com/item") && !lower.contains("reddit.com") {
                return u
            }
        }
        return nil
    }

    private var commentCountLabel: String {
        if let count = thread?.comments.count, count > 0 {
            return "Comments (\(count))"
        }
        if let n = thread?.numComments, n > 0 {
            return "Comments (\(n))"
        }
        return "Comments"
    }

    var body: some View {
        GeometryReader { geo in
            let canShowSideBySide = (resolvedArticleURL != nil) && (metrics.supportsSplitDiscussion && geo.size.width >= 680)
            let effectiveMode: Mode = (!canShowSideBySide && mode == .split) ? .comments : mode

            VStack(spacing: 0) {
                topDiscussionHeader(canShowSideBySide: canShowSideBySide, activeMode: effectiveMode)

                if effectiveMode == .split, let url = resolvedArticleURL, canShowSideBySide {
                    splitSurface(url: url, totalWidth: geo.size.width)
                } else if effectiveMode == .article, let url = resolvedArticleURL {
                    articleSurface(url: url)
                } else {
                    commentsSurface
                }
            }
            .background(palette.background)
            .onChange(of: canShowSideBySide) { _, isWide in
                if isWide {
                    mode = Mode(rawValue: preferredWideModeRaw) ?? .split
                } else if mode == .split {
                    mode = .comments
                }
            }
            .task(id: "\(target.kind.rawValue)-\(target.itemID)") {
                let expectedKey = "\(target.kind.rawValue)-\(target.itemID)"
                openedAt = Date()
                maxScrollDepth = 0
                didClickLink = false
                mode = canShowSideBySide ? (Mode(rawValue: preferredWideModeRaw) ?? .split) : .comments
                collapsedCommentIDs = []
                isSelfPostCollapsed = false
                if let cached = store.cachedDiscussion(for: target) {
                    threadKey = expectedKey
                    thread = cached
                    isLoading = false
                    return
                }
                thread = nil
                threadKey = expectedKey
                isLoading = true
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled, threadKey == expectedKey else { return }
                let loaded = await store.loadDiscussion(for: target, entry: entry)
                guard !Task.isCancelled, threadKey == expectedKey else { return }
                thread = loaded
                isLoading = false
            }
        }
        .sheet(item: Binding(
            get: { browserURL.map(IdentifiableURL.init(url:)) },
            set: { browserURL = $0?.url }
        )) { wrapped in
            SafariView(url: wrapped.url, entersReaderIfAvailable: store.preferences.safariReaderMode, accentColor: palette.accent)
                .ignoresSafeArea()
        }
        .onDisappear {
            guard mode == .comments || mode == .split else { return }
            let dwell = Date().timeIntervalSince(openedAt)
            if dwell >= 15 {
                store.recordBehavior(entryId: entry.id, eventType: .dwell, value: min(dwell, 300))
            }
            if maxScrollDepth >= 0.20 {
                store.recordBehavior(entryId: entry.id, eventType: .scrollDepth, value: maxScrollDepth)
            }
            if dwell < 6.0 && maxScrollDepth < 0.25 && !didClickLink {
                store.recordBehavior(entryId: entry.id, eventType: .bounce, value: dwell)
            }
        }
    }

    @ViewBuilder
    private func articleSurface(url: URL) -> some View {
        // HN/Reddit RSS bodies contain metadata stubs ("Article URL / Comments URL / Points"),
        // so always load the actual linked article webpage inside Side-by-Side / Article view.
        DiscussionWebView(url: url)
    }

    private func splitSurface(url: URL, totalWidth: CGFloat) -> some View {
        let isDuoUnfolded = metrics.formFactor == .duoUnfolded
        let commentsWidth: CGFloat = isDuoUnfolded
            ? CGFloat(metrics.leftPaneWidth)
            : min(460, max(320, totalWidth * 0.44))
        let gutterWidth: CGFloat = isDuoUnfolded ? CGFloat(metrics.hingeGutterWidth) : 1

        return HStack(spacing: 0) {
            commentsSurface
                .frame(width: commentsWidth)
                .clipped()

            ZStack {
                palette.background
                Rectangle()
                    .fill(palette.hairline)
                    .frame(width: 0.75)
            }
            .frame(width: gutterWidth)

            articleSurface(url: url)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        }
    }

    // MARK: - Pinned Top Article Banner & Mode Switcher

    private func topDiscussionHeader(canShowSideBySide: Bool, activeMode: Mode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let artURL = resolvedArticleURL {
                let host = (artURL.host(percentEncoded: false) ?? "article").replacingOccurrences(of: "www.", with: "")
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(target.kind.label.uppercased())
                                .font(.system(size: 9.5, weight: .heavy))
                                .tracking(0.6)
                                .foregroundStyle(palette.accent)
                            if let pts = thread?.points, pts > 0 {
                                Text("· \(pts) pts")
                                    .font(.system(size: 10, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(palette.metadata)
                            }
                            Text("· \(host)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(palette.metadata)
                                .lineLimit(1)
                        }
                        Text(entry.title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.titleUnread)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(ClassicMotion.feedback(reduceMotion: reduceMotion)) {
                            let next: Mode = canShowSideBySide
                                ? (activeMode == .split ? .comments : .split)
                                : (activeMode == .comments ? .article : .comments)
                            mode = next
                            if canShowSideBySide { preferredWideModeRaw = next.rawValue }
                        }
                        if mode == .article || mode == .split {
                            didClickLink = true
                            store.recordBehavior(entryId: entry.id, eventType: .linkClick, value: 1.0)
                        }
                    }

                    Button {
                        didClickLink = true
                        store.recordBehavior(entryId: entry.id, eventType: .linkClick, value: 1.0)
                        #if os(iOS)
                        browserURL = artURL
                        #else
                        PlatformBrowser.open(artURL)
                        #endif
                    } label: {
                        Image(systemName: "safari")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.titleUnread)
                            .frame(width: ClassicLayout.controlCompact, height: ClassicLayout.controlCompact)
                            .background(palette.elevatedBackground, in: Circle())
                            .overlay {
                                Circle().stroke(palette.hairline, lineWidth: 0.75)
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open original article in browser")
                }

                HStack(spacing: 4) {
                    modeTabButton(title: commentCountLabel, tab: .comments, activeMode: activeMode, persistWide: canShowSideBySide)
                    if canShowSideBySide {
                        modeTabButton(title: "Side by Side", tab: .split, activeMode: activeMode, persistWide: true)
                    }
                    modeTabButton(title: "Article", tab: .article, activeMode: activeMode, persistWide: canShowSideBySide)
                }
                .padding(3)
                .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(palette.hairline.opacity(0.6), lineWidth: 0.5)
                }
            } else {
                HStack(spacing: 6) {
                    Text(target.kind.label.uppercased())
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(palette.accent)
                    if let pts = thread?.points, pts > 0 {
                        Text("· \(pts) pts")
                            .font(.system(size: 10.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(palette.metadata)
                    }
                    Spacer()
                    Button {
                        didClickLink = true
                        store.recordBehavior(entryId: entry.id, eventType: .linkClick, value: 1.0)
                        #if os(iOS)
                        browserURL = target.commentsURL
                        #else
                        PlatformBrowser.open(target.commentsURL)
                        #endif
                    } label: {
                        Label("Open", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                }
                Text(entry.title)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(palette.titleUnread)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(palette.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.hairline).frame(height: 0.75)
        }
    }

    private func modeTabButton(title: String, tab: Mode, activeMode: Mode, persistWide: Bool) -> some View {
        let isActive = activeMode == tab
        return Button {
            withAnimation(ClassicMotion.feedback(reduceMotion: reduceMotion)) {
                mode = tab
                if persistWide {
                    preferredWideModeRaw = tab.rawValue
                }
            }
            if tab == .article || tab == .split {
                didClickLink = true
                store.recordBehavior(entryId: entry.id, eventType: .linkClick, value: 1.0)
            }
        } label: {
            Text(title)
                .font(.system(size: 13, weight: isActive ? .bold : .semibold))
                .foregroundStyle(isActive ? .white : palette.titleUnread.opacity(0.85))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(isActive ? palette.accent : Color.clear, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Comments Surface

    @ViewBuilder
    private var commentsSurface: some View {
        if isLoading && thread == nil {
            DiscussionSkeletonView()
                .transition(.opacity)
        } else if let thread, thread.fallbackWeb {
            VStack(spacing: 0) {
                DiscussionWebView(url: target.commentsURL)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if let thread {
            let visibleComments = DiscussionTreeHelper.visibleComments(
                from: thread.comments,
                collapsedIDs: collapsedCommentIDs
            )
            let rootIDs = DiscussionTreeHelper.allRootCommentIDs(in: thread.comments)
            let allRootsCollapsed = !rootIDs.isEmpty && rootIDs.isSubset(of: collapsedCommentIDs)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    if !thread.selfText.isEmpty {
                        VStack(alignment: .leading, spacing: isSelfPostCollapsed ? 0 : 6) {
                            HStack(spacing: 6) {
                                Text("POST BY \(thread.author.uppercased())")
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(0.5)
                                    .foregroundStyle(palette.accent)
                                Spacer(minLength: 4)
                                if isSelfPostCollapsed {
                                    Text("+ Expand post")
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(palette.accent)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(palette.accentSoft, in: Capsule())
                                } else {
                                    Text("[–]")
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(palette.metadata)
                                }
                            }
                            if !isSelfPostCollapsed {
                                Text(commentAttributedText(thread.selfText, size: 14.5))
                                    .lineSpacing(4)
                                    .foregroundStyle(palette.titleUnread.opacity(0.92))
                                    .tint(palette.accent)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, isSelfPostCollapsed ? 9 : 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(palette.hairline.opacity(0.6), lineWidth: 0.6)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                isSelfPostCollapsed.toggle()
                            }
                            Haptics.subtleSelection()
                        }
                        .padding(.bottom, 4)
                    }

                    if rootIDs.count >= 2 {
                        HStack {
                            Text("\(rootIDs.count) threads · tap any comment to collapse")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(palette.metadata)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    if allRootsCollapsed {
                                        collapsedCommentIDs.subtract(rootIDs)
                                    } else {
                                        collapsedCommentIDs.formUnion(rootIDs)
                                    }
                                }
                                Haptics.subtleSelection()
                            } label: {
                                Text(allRootsCollapsed ? "Expand all" : "Collapse all")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(palette.accent)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 2)
                        .padding(.bottom, 2)
                    }

                    if visibleComments.isEmpty {
                        Text("No comments yet.")
                            .font(.subheadline)
                            .foregroundStyle(palette.metadata)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(visibleComments) { item in
                            commentRow(item)
                        }
                    }

                    Button {
                        didClickLink = true
                        store.recordBehavior(entryId: entry.id, eventType: .linkClick, value: 1.0)
                        #if os(iOS)
                        browserURL = target.commentsURL
                        #else
                        PlatformBrowser.open(target.commentsURL)
                        #endif
                    } label: {
                        Label("Open on \(target.kind.label)", systemImage: "arrow.up.right.square")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(palette.hairline, lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 12)
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, ClassicLayout.pageMargin(isNarrow: false))
                .padding(.top, ClassicSpace.sm)
                .padding(.bottom, hasSystemVerticalBar ? ClassicSpace.lg : 88)
                .frame(maxWidth: .infinity)
            }
            .onScrollGeometryChange(for: Double.self) { geo in
                let maxOffset = max(1.0, geo.contentSize.height - geo.containerSize.height)
                if geo.contentSize.height <= geo.containerSize.height + 24 { return 1.0 }
                let y = geo.contentOffset.y + geo.contentInsets.top
                return min(1.0, max(0.0, y / maxOffset))
            } action: { _, newDepth in
                if newDepth > maxScrollDepth { maxScrollDepth = newDepth }
            }
            .environment(\.openURL, OpenURLAction { url in
                didClickLink = true
                store.recordBehavior(entryId: entry.id, eventType: .linkClick, value: 1.0)
                #if os(iOS)
                browserURL = url
                #else
                PlatformBrowser.open(url)
                #endif
                return .handled
            })
        }
    }

    private func toggleCollapse(_ id: String) {
        withAnimation(.easeInOut(duration: 0.16)) {
            if collapsedCommentIDs.contains(id) {
                collapsedCommentIDs.remove(id)
            } else {
                collapsedCommentIDs.insert(id)
            }
        }
        Haptics.subtleSelection()
    }

    private func commentAttributedText(_ raw: String, size: CGFloat) -> AttributedString {
        let decoded = HTMLContentParser.decodeHTMLEntities(raw)
        let runs = XPostFormatter.tokenizeTweetParagraph(decoded)
        var combined = AttributedString()
        for run in runs {
            switch run {
            case .plain(let s), .bold(let s):
                var part = AttributedString(s)
                part.font = .system(size: size)
                combined.append(part)
            case .italic(let s):
                var part = AttributedString(s)
                part.font = .system(size: size).italic()
                combined.append(part)
            case .code(let s):
                var part = AttributedString(s)
                part.font = .system(size: max(12, size - 1.5), design: .monospaced)
                combined.append(part)
            case .link(let text, let url):
                var part = AttributedString(text)
                part.font = .system(size: size)
                part.link = url
                part.underlineStyle = .single
                combined.append(part)
            }
        }
        return combined
    }

    private func commentRow(_ item: VisibleDiscussionComment) -> some View {
        let comment = item.comment
        let isCollapsed = item.isCollapsed
        let hiddenCount = item.hiddenDescendantCount
        let indent = CGFloat(min(comment.depth, 5)) * 12
        let depthColors: [Color] = [
            palette.accent,
            Color(hex: 0x4EA1F3),
            Color(hex: 0xE5A032),
            Color(hex: 0xB37FEB),
            Color(hex: 0xF27474)
        ]
        let railColor = comment.depth == 0 ? palette.hairline : depthColors[(comment.depth - 1) % depthColors.count].opacity(0.75)

        return HStack(alignment: .top, spacing: 2) {
            if comment.depth > 0 {
                ZStack {
                    Color.clear
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(railColor)
                        .frame(width: 2.5)
                }
                .frame(width: 14)
                .contentShape(Rectangle())
                .onTapGesture {
                    toggleCollapse(item.rootCommentID)
                }
                .accessibilityLabel("Collapse parent thread")
            }

            VStack(alignment: .leading, spacing: isCollapsed ? 0 : 5) {
                HStack(spacing: 6) {
                    Text(comment.author)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(comment.isOP ? palette.accent : palette.titleUnread)
                    if comment.isOP {
                        Text("OP")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(palette.accent, in: Capsule())
                    }
                    if let pts = comment.points {
                        Text("\(pts) pts")
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(palette.metadata)
                    }
                    let age = relativeTime(from: comment.createdAt)
                    if !age.isEmpty {
                        Text("· \(age)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.metadata)
                    }
                    Spacer(minLength: 4)
                    if isCollapsed {
                        Text(hiddenCount > 0 ? "+\(hiddenCount) more" : "+")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(palette.accentSoft, in: Capsule())
                    } else {
                        Text("[–]")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.metadata)
                    }
                }

                if !isCollapsed {
                    Text(commentAttributedText(comment.text, size: 14))
                        .lineSpacing(4)
                        .foregroundStyle(palette.titleUnread.opacity(0.92))
                        .tint(palette.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, isCollapsed ? 7 : 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                comment.depth == 0 ? palette.cardBackground : palette.elevatedBackground.opacity(0.7),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                if comment.depth == 0 {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(palette.hairline.opacity(0.75), lineWidth: 0.6)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                toggleCollapse(comment.id)
            }
            .contextMenu {
                Button {
                    toggleCollapse(comment.id)
                } label: {
                    Label(isCollapsed ? "Expand Comment" : "Collapse Comment", systemImage: isCollapsed ? "plus.rectangle" : "minus.rectangle")
                }
                if comment.depth > 0 {
                    Button {
                        toggleCollapse(item.rootCommentID)
                    } label: {
                        Label("Collapse Root Thread", systemImage: "arrow.up.to.line.compact")
                    }
                }
                Divider()
                Button {
                    PairingClipboard.copy(comment.text)
                    Haptics.subtleSelection()
                } label: {
                    Label("Copy Comment", systemImage: "doc.on.doc")
                }
                if let onAskPassage {
                    Button {
                        onAskPassage(comment.text)
                    } label: {
                        Label("Ask About This Comment", systemImage: "text.magnifyingglass")
                    }
                }
            }
        }
        .padding(.leading, max(0, indent - (comment.depth > 0 ? 8 : 0)))
    }

    private func relativeTime(from iso: String) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fmt.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
        guard let date else {
            return iso.range(of: "^[0-9]+[mhd]$", options: .regularExpression) == nil ? "" : iso
        }
        let diff = Int(max(0, Date().timeIntervalSince(date)))
        if diff < 3600 { return "\(max(1, diff / 60))m" }
        if diff < 86400 { return "\(diff / 3600)h" }
        return "\(diff / 86400)d"
    }
}

#if canImport(UIKit)
private struct DiscussionWebView: UIViewRepresentable {
    let url: URL

    final class Coordinator {
        var lastURL: String?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastURL != url.absoluteString {
            context.coordinator.lastURL = url.absoluteString
            uiView.load(URLRequest(url: url))
        }
    }
}
#else
private struct DiscussionWebView: NSViewRepresentable {
    let url: URL

    final class Coordinator {
        var lastURL: String?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if context.coordinator.lastURL != url.absoluteString {
            context.coordinator.lastURL = url.absoluteString
            nsView.load(URLRequest(url: url))
        }
    }
}
#endif
