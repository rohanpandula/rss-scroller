import RSSScrollerCore
import SwiftUI

struct ArticleDetailView: View {
    let entry: RSSEntry
    let onTapContent: () -> Void
    var onAskPassage: ((String) -> Void)? = nil

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.hasSystemVerticalBar) private var hasSystemVerticalBar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lightboxURL: URL?
    @State private var browserURL: URL?
    @State private var didAttemptAutoFetch = false
    @State private var didLogFinish = false
    @State private var openedAt: Date = Date()
    @State private var maxScrollDepth: Double = 0
    @State private var visibleBlockEnteredAt: [Int: Date] = [:]
    @State private var blockDwellSeconds: [Int: Double] = [:]
    @State private var didClickLink = false
    @State private var didHighlight = false
    @State private var highlightedBlockIndices: Set<Int> = []
    @State private var showShareSheet = false
    @State private var copyToast: String? = nil
    @State private var copyToastTask: Task<Void, Never>? = nil

    private var currentEntry: RSSEntry {
        store.allCachedEntriesByID[entry.id] ?? entry
    }

    private var isSingleXPost: Bool {
        currentEntry.isXPost && !currentEntry.isXCluster
    }

    private var parsedXPost: ParsedXPost? {
        guard isSingleXPost else { return nil }
        return XPostFormatter.parseSinglePost(entry: currentEntry)
    }

    private var blocks: [ArticleBlock] {
        let sourceHTML = currentEntry.isXCluster
            ? XPostFormatter.cleanClusterHTML(currentEntry.content)
            : currentEntry.content
        return HTMLContentParser.parseArticleBlocks(
            html: sourceHTML,
            baseURL: URL(string: currentEntry.url)
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ClassicSpace.lg) {
                if let xPost = parsedXPost {
                    xPostContent(xPost)
                } else {
                    standardArticleContent
                }

                actionFooter
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, ClassicLayout.pageMargin(isNarrow: false))
            .padding(.top, ClassicSpace.sm)
            .padding(.bottom, hasSystemVerticalBar ? ClassicSpace.lg : 76)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTapContent)
        }
        .background(palette.background)
        .clipped()
        .onScrollGeometryChange(for: Double.self) { geo in
            let maxOffset = max(1.0, geo.contentSize.height - geo.containerSize.height)
            if geo.contentSize.height <= geo.containerSize.height + 24 {
                return 1.0
            }
            let y = geo.contentOffset.y + geo.contentInsets.top
            return min(1.0, max(0.0, y / maxOffset))
        } action: { _, newDepth in
            if newDepth > maxScrollDepth {
                maxScrollDepth = newDepth
            }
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
        .sheet(item: Binding(
            get: { browserURL.map(IdentifiableURL.init(url:)) },
            set: { browserURL = $0?.url }
        )) { wrapped in
            SafariView(url: wrapped.url, entersReaderIfAvailable: store.preferences.safariReaderMode, accentColor: palette.accent)
                .ignoresSafeArea()
        }
        .platformFullScreenOrSheet(item: Binding(
            get: { lightboxURL.map(IdentifiableURL.init(url:)) },
            set: { lightboxURL = $0?.url }
        )) { wrapped in
            ImageLightboxView(url: wrapped.url)
        }
        .sheet(isPresented: $showShareSheet) {
            SharePostSheet(
                entry: currentEntry,
                youtubeSummary: currentEntry.youtubeVideoID.flatMap { store.youtubeSummaries[$0] }
            ) { message in
                showCopyToast(message)
            }
            .environment(\.classicPalette, palette)
            .preferredColorScheme(palette.isDark ? .dark : .light)
        }
        .overlay(alignment: .bottom) {
            if let copyToast {
                Text(copyToast)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(palette.accent, in: Capsule())
                    .padding(.bottom, 16)
                    .transition(ClassicMotion.toastTransition(reduceMotion: reduceMotion))
            }
        }
        .task(id: entry.id) {
            openedAt = Date()
            maxScrollDepth = 0
            visibleBlockEnteredAt = [:]
            blockDwellSeconds = [:]
            didClickLink = false
            didHighlight = false
            didLogFinish = false
            highlightedBlockIndices = []
            guard !didAttemptAutoFetch,
                  store.preferences.autoFetchFullTextWhenShort,
                  !currentEntry.isXPost,
                  !currentEntry.isYouTubeVideo,
                  currentEntry.snippet.count < 280 else { return }
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            didAttemptAutoFetch = true
            _ = await store.fetchFullContent(for: entry.id)
        }
        .onDisappear {
            copyToastTask?.cancel()
            copyToastTask = nil
            copyToast = nil
            emitReadingTelemetry()
        }
    }

    private func showCopyToast(_ message: String) {
        copyToastTask?.cancel()
        withAnimation(ClassicMotion.enter(reduceMotion: reduceMotion)) {
            copyToast = message
        }
        copyToastTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(ClassicMotion.exit(reduceMotion: reduceMotion)) {
                copyToast = nil
            }
        }
    }

    private func markBlockHighlighted(_ idx: Int) {
        didHighlight = true
        highlightedBlockIndices.insert(idx)
        store.recordBehavior(entryId: entry.id, eventType: .highlight, value: 1.0)
    }

    private func emitReadingTelemetry() {
        let now = Date()
        let dwell = now.timeIntervalSince(openedAt)
        for (idx, entered) in visibleBlockEnteredAt {
            blockDwellSeconds[idx, default: 0] += now.timeIntervalSince(entered)
        }
        visibleBlockEnteredAt = [:]

        let peakParagraphDwell = blockDwellSeconds.values.max() ?? 0
        if dwell >= 15 {
            store.recordBehavior(entryId: entry.id, eventType: .dwell, value: min(dwell, 300))
        }
        if maxScrollDepth >= 0.20 {
            store.recordBehavior(entryId: entry.id, eventType: .scrollDepth, value: maxScrollDepth)
        }
        if maxScrollDepth >= 0.85 && dwell >= 5 && !didLogFinish {
            didLogFinish = true
            store.recordBehavior(entryId: entry.id, eventType: .finish, value: 1.0)
        }
        if peakParagraphDwell >= 4.0 {
            store.recordBehavior(entryId: entry.id, eventType: .paragraphDwell, value: min(peakParagraphDwell, 90))
        }
        if dwell < 6.0 && maxScrollDepth < 0.25 && !didClickLink && !didHighlight {
            store.recordBehavior(entryId: entry.id, eventType: .bounce, value: dwell)
        }
    }

    private func blockPlainText(_ block: ArticleBlock) -> String? {
        switch block {
        case .heading(_, _, let text), .blockquote(_, let text): return text
        case .paragraph(_, let runs), .listItem(_, _, _, let runs):
            return runs.map {
                switch $0 {
                case .plain(let s), .bold(let s), .italic(let s), .code(let s): s
                case .link(let t, _): t
                }
            }.joined()
        default: return nil
        }
    }

    @ViewBuilder
    private var standardArticleContent: some View {
        headerSection

        if store.preferences.dedupeEnabled, let cluster = store.cluster(containing: currentEntry.id) {
            inlineClusterStrip(cluster)
        }

        if let hero = store.heroImageURL(for: currentEntry),
           !blocks.contains(where: { if case .image(_, let u, _) = $0 { return u == hero }; return false }) {
            CachedAsyncImage(url: hero, contentMode: .fit, cornerRadius: 10)
                .frame(maxWidth: .infinity)
                .onTapGesture { lightboxURL = hero }
        }

        if blocks.isEmpty {
            Text(currentEntry.snippet.isEmpty ? "Tap Fetch Full Article or Visit Website to read this story." : currentEntry.snippet)
                .font(ClassicTypography.readerFont(family: store.preferences.fontFamily, size: store.preferences.fontSize))
                .foregroundStyle(palette.snippet)
                .lineSpacing(store.preferences.lineSpacing.lineSpacingPoints)
        } else {
            ForEach(Array(blocks.enumerated()), id: \.element.id) { idx, block in
                let isHighlighted = highlightedBlockIndices.contains(idx)
                HStack(alignment: .top, spacing: 0) {
                    if isHighlighted {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(palette.accent)
                            .frame(width: 3)
                            .padding(.trailing, 8)
                    }
                    ArticleBlockView(block: block, onImageTap: { url in
                        lightboxURL = url
                    })
                }
                .padding(.vertical, isHighlighted ? 4 : 0)
                .background(
                    isHighlighted ? palette.accentSoft : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .onAppear {
                    visibleBlockEnteredAt[idx] = Date()
                }
                .onDisappear {
                    if let entered = visibleBlockEnteredAt.removeValue(forKey: idx) {
                        blockDwellSeconds[idx, default: 0] += Date().timeIntervalSince(entered)
                    }
                }
                .contextMenu {
                    if let snippet = blockPlainText(block), !snippet.isEmpty {
                        Button {
                            markBlockHighlighted(idx)
                            PairingClipboard.copy(snippet)
                            Haptics.subtleSelection()
                        } label: {
                            Label("Highlight & Copy Passage", systemImage: "highlighter")
                        }
                        if let onAskPassage {
                            Button {
                                markBlockHighlighted(idx)
                                onAskPassage(snippet)
                            } label: {
                                Label("Ask About This Passage", systemImage: "text.magnifyingglass")
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func xPostContent(_ post: ParsedXPost) -> some View {
        xPostHeaderSection(post)

        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(post.paragraphs.enumerated()), id: \.offset) { idx, runs in
                let rawBlock = ArticleBlock.paragraph(id: 90_000 + idx, runs: runs)
                let block: ArticleBlock = {
                    if let plain = blockPlainText(rawBlock)?.trimmingCharacters(in: .whitespaces),
                       plain.hasPrefix(">") {
                        let quoted = String(plain.dropFirst()).trimmingCharacters(in: .whitespaces)
                        if !quoted.isEmpty {
                            return .blockquote(id: 90_000 + idx, text: quoted)
                        }
                    }
                    return rawBlock
                }()
                let isHighlighted = highlightedBlockIndices.contains(idx)
                HStack(alignment: .top, spacing: 0) {
                    if isHighlighted {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(palette.accent)
                            .frame(width: 3)
                            .padding(.trailing, 8)
                    }
                    ArticleBlockView(
                        block: block,
                        onImageTap: nil,
                        fontSizeOverride: store.preferences.fontSize + 1.0
                    )
                }
                .padding(.vertical, isHighlighted ? 4 : 0)
                .background(
                    isHighlighted ? palette.accentSoft : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .onAppear {
                    visibleBlockEnteredAt[idx] = Date()
                }
                .onDisappear {
                    if let entered = visibleBlockEnteredAt.removeValue(forKey: idx) {
                        blockDwellSeconds[idx, default: 0] += Date().timeIntervalSince(entered)
                    }
                }
                .contextMenu {
                    if let snippet = blockPlainText(block), !snippet.isEmpty {
                        Button {
                            markBlockHighlighted(idx)
                            PairingClipboard.copy(snippet)
                            Haptics.subtleSelection()
                        } label: {
                            Label("Highlight & Copy Passage", systemImage: "highlighter")
                        }
                        if let onAskPassage {
                            Button {
                                markBlockHighlighted(idx)
                                onAskPassage(snippet)
                            } label: {
                                Label("Ask About This Passage", systemImage: "text.magnifyingglass")
                            }
                        }
                    }
                }
            }
        }

        if let hero = store.heroImageURL(for: currentEntry) {
            CachedAsyncImage(url: hero, contentMode: .fit, cornerRadius: 12)
                .frame(maxWidth: .infinity)
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.75)
                }
                .onTapGesture { lightboxURL = hero }
        }

        if !post.quotedPosts.isEmpty {
            VStack(spacing: 8) {
                ForEach(post.quotedPosts) { quoted in
                    xLinkCard(
                        icon: "quote.opening",
                        title: quoted.handle.map { "Quoted \($0)" } ?? "Quoted post on X",
                        subtitle: "x.com",
                        url: quoted.url
                    )
                }
            }
        }

        if !post.externalLinks.isEmpty {
            VStack(spacing: 8) {
                ForEach(post.externalLinks) { ext in
                    xLinkCard(
                        icon: "link",
                        title: ext.display,
                        subtitle: ext.url.host(percentEncoded: false) ?? "External link",
                        url: ext.url
                    )
                }
            }
        }

        if (post.metrics.map { !$0.isEmpty } ?? false) || (post.reason?.isEmpty == false) {
            VStack(alignment: .leading, spacing: 10) {
                Rectangle()
                    .fill(palette.hairline)
                    .frame(height: 0.75)

                if let metrics = post.metrics, !metrics.isEmpty {
                    HStack(spacing: 16) {
                        if let likes = metrics.likes {
                            xMetricBadge(icon: "heart", value: likes, label: likes == "1" ? "like" : "likes")
                        }
                        if let reposts = metrics.reposts {
                            xMetricBadge(icon: "arrow.2.squarepath", value: reposts, label: reposts == "1" ? "repost" : "reposts")
                        }
                        if let bookmarks = metrics.bookmarks {
                            xMetricBadge(icon: "bookmark", value: bookmarks, label: bookmarks == "1" ? "bookmark" : "bookmarks")
                        }
                        Spacer(minLength: 0)
                    }
                }

                if let reason = post.reason, !reason.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "circle.fill")
                            .font(.system(size: 5))
                            .foregroundStyle(palette.accent)
                        Text(reason)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.metadata)
                            .lineLimit(2)
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    private func xPostHeaderSection(_ post: ParsedXPost) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(palette.elevatedBackground)
                        .frame(width: 40, height: 40)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.75)
                        }
                    Text("𝕏")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(palette.titleUnread)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(post.handle)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(palette.titleUnread)
                        .lineLimit(1)
                    Text(formattedDate(currentEntry.publishedAt))
                        .font(.system(size: 12.5))
                        .foregroundStyle(palette.metadata)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if currentEntry.starred {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.accent)
                }
                Text("ON X")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(palette.accentSoft, in: Capsule())
            }

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.75)
        }
    }

    private func xMetricBadge(icon: String, value: String, label: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.metadata)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(palette.titleUnread.opacity(0.9))
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(palette.metadata)
        }
    }

    private func xLinkCard(icon: String, title: String, subtitle: String, url: URL) -> some View {
        Button {
            didClickLink = true
            store.recordBehavior(entryId: entry.id, eventType: .linkClick, value: 1.0)
            #if os(iOS)
            browserURL = url
            #else
            PlatformBrowser.open(url)
            #endif
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(width: 32, height: 32)
                    .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.titleUnread)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.metadata)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.metadata)
            }
            .padding(12)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                FeedFaviconView(feedId: currentEntry.feedId, fallbackTitle: currentEntry.sourceTitle, size: 17)
                Text(currentEntry.sourceTitle.uppercased())
                    .font(.system(size: 11.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(palette.accent)
                Spacer()
                if currentEntry.starred {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.accent)
                }
            }

            Text(HeadlineBalancer.balanceForEditorialDisplay(currentEntry.title))
                .font(ClassicTypography.readerFont(family: store.preferences.fontFamily, size: min(30, store.preferences.fontSize + 9), weight: .bold))
                .foregroundStyle(palette.titleUnread)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(currentEntry.title)

            Text([currentEntry.author, formattedDate(currentEntry.publishedAt),
                  "\(currentEntry.effectiveReadingTimeMinutes) min read"]
                .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 13))
                .foregroundStyle(palette.metadata)
                .fixedSize(horizontal: false, vertical: true)

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.75)
                .padding(.top, 4)
        }
    }

    @ViewBuilder
    private func inlineClusterStrip(_ cluster: StoryCluster) -> some View {
        let members = store.clusterMembers(for: cluster)
        if members.count >= 2 {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.accent)
                    Text("\(members.count) sources covering this story")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(palette.titleUnread)
                    Spacer()
                }
                if !cluster.divergenceNote.isEmpty {
                    Text(cluster.divergenceNote)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color(hex: 0xE5A032))
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(members) { member in
                            let isCurrent = member.id == currentEntry.id
                            Button {
                                if !isCurrent {
                                    store.openArticle(member, within: members)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    FeedFaviconView(feedId: member.feedId, fallbackTitle: member.sourceTitle, size: 13)
                                    Text(member.sourceTitle)
                                        .font(.system(size: 11.5, weight: isCurrent ? .bold : .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(isCurrent ? .white : palette.titleUnread)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(isCurrent ? palette.accent : palette.elevatedBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(12)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.75)
            }
        }
    }

    private var actionFooter: some View {
        VStack(spacing: 12) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.75)
                .padding(.top, 8)

            Button {
                showShareSheet = true
            } label: {
                Label(
                    currentEntry.isXCluster ? "Share / Copy All Text & Links" : "Share / Copy All Text",
                    systemImage: "square.and.arrow.up"
                )
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.titleUnread)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.9)
                }
            }
            .buttonStyle(.plain)

            if let url = URL(string: currentEntry.url) {
                Button {
                    didClickLink = true
                    store.recordBehavior(entryId: entry.id, eventType: .linkClick, value: 1.0)
                    #if os(iOS)
                    browserURL = url
                    #else
                    PlatformBrowser.open(url)
                    #endif
                } label: {
                    HStack(spacing: 8) {
                        Text(currentEntry.isXPost && !currentEntry.isXCluster ? "OPEN ON X" : "VISIT WEBSITE")
                            .font(.system(size: 13.5, weight: .bold))
                            .tracking(0.9)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12.5, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(palette.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            if !currentEntry.commentsURL.isEmpty, let commentsURL = URL(string: currentEntry.commentsURL) {
                Button {
                    didClickLink = true
                    store.recordBehavior(entryId: entry.id, eventType: .linkClick, value: 1.0)
                    #if os(iOS)
                    browserURL = commentsURL
                    #else
                    PlatformBrowser.open(commentsURL)
                    #endif
                } label: {
                    Label("Open Comments", systemImage: "bubble.left.and.bubble.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.snippet)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 10)
    }

    private func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}

struct ArticleBlockView: View {
    let block: ArticleBlock
    let onImageTap: ((URL) -> Void)?
    var fontSizeOverride: Double? = nil

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette

    var body: some View {
        let family = store.preferences.fontFamily
        let baseSize = fontSizeOverride ?? store.preferences.fontSize
        let lineSpacing = store.preferences.lineSpacing.lineSpacingPoints

        switch block {
        case .heading(_, let level, let text):
            Text(text)
                .font(ClassicTypography.readerFont(
                    family: family,
                    size: level <= 2 ? baseSize + 5 : baseSize + 2.5,
                    weight: .bold
                ))
                .foregroundStyle(palette.titleUnread)
                .padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .paragraph(_, let runs):
            Text(attributed(from: runs, family: family, size: baseSize))
                .lineSpacing(lineSpacing)
                .foregroundStyle(palette.titleUnread.opacity(palette.isDark ? 0.92 : 0.95))
                .tint(palette.accent)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .blockquote(_, let text):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(palette.accent)
                    .frame(width: 3)
                Text(text)
                    .font(ClassicTypography.readerFont(family: family, size: max(14, baseSize - 0.5), italic: true))
                    .foregroundStyle(palette.snippet)
                    .lineSpacing(lineSpacing)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 4)

        case .listItem(_, let ordered, let index, let runs):
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(ordered ? "\(index)." : "•")
                    .font(.system(size: baseSize, weight: .semibold))
                    .foregroundStyle(palette.accent)
                    .frame(minWidth: ordered ? 20 : 12, alignment: .trailing)
                Text(attributed(from: runs, family: family, size: baseSize))
                    .lineSpacing(lineSpacing)
                    .foregroundStyle(palette.titleUnread.opacity(0.93))
                    .tint(palette.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

        case .codeBlock(_, let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: max(12.5, baseSize - 3), design: .monospaced))
                    .foregroundStyle(palette.titleUnread)
                    .padding(14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.5)
            }

        case .image(_, let url, let alt):
            VStack(alignment: .leading, spacing: 5) {
                CachedAsyncImage(url: url, contentMode: .fit, cornerRadius: 8)
                    .frame(maxWidth: .infinity)
                    .onTapGesture {
                        onImageTap?(url)
                    }
                if let alt, !alt.isEmpty {
                    Text(alt)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.metadata)
                }
            }

        case .divider:
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.75)
                .padding(.vertical, 8)
        }
    }

    private func attributed(from runs: [InlineTextRun], family: ReaderFontFamily, size: Double) -> AttributedString {
        var combined = AttributedString()
        for run in runs {
            switch run {
            case .plain(let text):
                var part = AttributedString(text)
                part.font = ClassicTypography.readerFont(family: family, size: size)
                combined.append(part)
            case .bold(let text):
                var part = AttributedString(text)
                part.font = ClassicTypography.readerFont(family: family, size: size, weight: .bold)
                combined.append(part)
            case .italic(let text):
                var part = AttributedString(text)
                part.font = ClassicTypography.readerFont(family: family, size: size, italic: true)
                combined.append(part)
            case .code(let text):
                var part = AttributedString(text)
                part.font = .system(size: max(12.5, size - 2), design: .monospaced)
                part.backgroundColor = palette.elevatedBackground
                combined.append(part)
            case .link(let text, let url):
                var part = AttributedString(text)
                part.font = ClassicTypography.readerFont(family: family, size: size)
                part.link = url
                part.underlineStyle = .single
                combined.append(part)
            }
        }
        return combined
    }
}
