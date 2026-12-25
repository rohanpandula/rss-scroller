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
        case article
        var id: String { rawValue }
    }

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette

    @State private var mode: Mode = .comments
    @State private var thread: DiscussionThread?
    @State private var isLoading = false
    @State private var collapsedCommentIDs: Set<String> = []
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

    private var effectiveArticleEntry: RSSEntry {
        guard let artURL = resolvedArticleURL, artURL.absoluteString != entry.url else {
            return entry
        }
        return RSSEntry(
            id: entry.id,
            feedId: entry.feedId,
            title: entry.title,
            url: artURL.absoluteString,
            commentsURL: target.commentsURL.absoluteString,
            author: entry.author,
            content: "",
            publishedAt: entry.publishedAt,
            createdAt: entry.createdAt,
            status: entry.status,
            starred: entry.starred,
            readingTime: entry.readingTime,
            feed: entry.feed,
            enclosures: entry.enclosures
        )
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
        VStack(spacing: 0) {
            topDiscussionHeader

            if mode == .article, resolvedArticleURL != nil {
                ArticleDetailView(
                    entry: effectiveArticleEntry,
                    onTapContent: onTapContent,
                    onAskPassage: onAskPassage
                )
            } else {
                commentsSurface
            }
        }
        .background(palette.background)
        .sheet(item: Binding(
            get: { browserURL.map(IdentifiableURL.init(url:)) },
            set: { browserURL = $0?.url }
        )) { wrapped in
            SafariView(url: wrapped.url, entersReaderIfAvailable: store.preferences.safariReaderMode, accentColor: palette.accent)
                .ignoresSafeArea()
        }
        .task(id: "\(target.kind.rawValue)-\(target.itemID)") {
            openedAt = Date()
            maxScrollDepth = 0
            didClickLink = false
            mode = .comments
            isLoading = true
            thread = await store.loadDiscussion(for: target, entry: entry)
            isLoading = false
        }
        .onDisappear {
            guard mode == .comments else { return }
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

    // MARK: - Pinned Top Article Banner & Mode Switcher

    private var topDiscussionHeader: some View {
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
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            mode = mode == .comments ? .article : .comments
                        }
                        if mode == .article {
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
                            .foregroundStyle(palette.snippet)
                            .frame(width: 34, height: 34)
                            .background(palette.elevatedBackground, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open original article in browser")
                }

                Picker("View", selection: $mode) {
                    Text(commentCountLabel).tag(Mode.comments)
                    Text("Article").tag(Mode.article)
                }
                .pickerStyle(.segmented)
                .onChange(of: mode) { _, newMode in
                    if newMode == .article {
                        didClickLink = true
                        store.recordBehavior(entryId: entry.id, eventType: .linkClick, value: 1.0)
                    }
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
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 56)
        .padding(.bottom, 10)
        .background(palette.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.hairline).frame(height: 0.75)
        }
    }

    // MARK: - Comments Surface

    @ViewBuilder
    private var commentsSurface: some View {
        if isLoading && thread == nil {
            VStack(spacing: 10) {
                Spacer()
                ProgressView().tint(palette.accent)
                Text("Loading \(target.kind.label) comments…")
                    .font(.subheadline)
                    .foregroundStyle(palette.metadata)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let thread, thread.fallbackWeb {
            VStack(spacing: 0) {
                DiscussionWebView(url: target.commentsURL)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.bottom, 64)
            }
        } else if let thread {
            let visibleComments = computeVisibleComments(from: thread.comments)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if !thread.selfText.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("POST BY \(thread.author.uppercased())")
                                    .font(.system(size: 10, weight: .bold))
                                    .tracking(0.5)
                                    .foregroundStyle(palette.accent)
                                Spacer()
                            }
                            Text(thread.selfText)
                                .font(.system(size: 14.5))
                                .lineSpacing(4)
                                .foregroundStyle(palette.titleUnread.opacity(0.92))
                                .textSelection(.enabled)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .padding(.bottom, 4)
                    }

                    if visibleComments.isEmpty {
                        Text("No comments yet.")
                            .font(.subheadline)
                            .foregroundStyle(palette.metadata)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(visibleComments) { item in
                            commentRow(item.comment, hiddenCount: item.hiddenChildren)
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
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 88)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(perform: onTapContent)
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

    private struct VisibleComment: Identifiable {
        let comment: DiscussionComment
        let hiddenChildren: Int
        var id: String { comment.id }
    }

    private func computeVisibleComments(from all: [DiscussionComment]) -> [VisibleComment] {
        var result: [VisibleComment] = []
        var i = 0
        while i < all.count {
            let c = all[i]
            if collapsedCommentIDs.contains(c.id) {
                var j = i + 1
                while j < all.count && all[j].depth > c.depth {
                    j += 1
                }
                result.append(VisibleComment(comment: c, hiddenChildren: j - i - 1))
                i = j
            } else {
                result.append(VisibleComment(comment: c, hiddenChildren: 0))
                i += 1
            }
        }
        return result
    }

    private func commentRow(_ comment: DiscussionComment, hiddenCount: Int) -> some View {
        let indent = CGFloat(min(comment.depth, 5)) * 12
        let isCollapsed = collapsedCommentIDs.contains(comment.id)
        let depthColors: [Color] = [
            palette.accent,
            Color(hex: 0x4EA1F3),
            Color(hex: 0xE5A032),
            Color(hex: 0xB37FEB),
            Color(hex: 0xF27474)
        ]
        let railColor = comment.depth == 0 ? palette.hairline : depthColors[(comment.depth - 1) % depthColors.count].opacity(0.65)

        return HStack(alignment: .top, spacing: 8) {
            if comment.depth > 0 {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(railColor)
                    .frame(width: 2.5)
            }

            VStack(alignment: .leading, spacing: 5) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isCollapsed {
                            collapsedCommentIDs.remove(comment.id)
                        } else {
                            collapsedCommentIDs.insert(comment.id)
                        }
                    }
                    Haptics.subtleSelection()
                } label: {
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
                        if !comment.createdAt.isEmpty {
                            Text("· \(relativeTime(from: comment.createdAt))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(palette.metadata)
                        }
                        Spacer()
                        if isCollapsed {
                            Text(hiddenCount > 0 ? "+\(hiddenCount) hidden" : "collapsed")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(palette.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !isCollapsed {
                    Text(comment.text)
                        .font(.system(size: 14))
                        .lineSpacing(4)
                        .foregroundStyle(palette.titleUnread.opacity(0.92))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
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
        }
        .padding(.leading, indent)
    }

    private func relativeTime(from iso: String) -> String {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fmt.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
        guard let date else { return "" }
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
