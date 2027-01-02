import RSSScrollerCore
import SwiftUI

struct ArticleRowView: View {
    let entry: RSSEntry
    let viewMode: FeedViewMode
    let density: ViewDensity
    var hideSourceName: Bool = false
    var onOpenWebsite: (() -> Void)?

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var compact: Bool { density == .compact }
    private var isDuoCover: Bool { metrics.formFactor == .duoCover }

    private var activeCluster: StoryCluster? {
        store.preferences.dedupeEnabled ? store.cluster(forPrimaryID: entry.id) : nil
    }

    private var ytSummary: YouTubeSummary? {
        entry.youtubeVideoID.flatMap { store.youtubeSummaries[$0] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            rowContent
            if let cluster = activeCluster {
                clusterFooter(cluster)
            }
        }
    }

    @ViewBuilder
    private var rowContent: some View {
        switch viewMode {
        case .titleOnly:
            titleOnlyBody
        case .magazine:
            magazineBody
        case .cards:
            cardBody
        case .fullArticles:
            fullArticleInlineBody
        }
    }

    @ViewBuilder
    private func clusterFooter(_ cluster: StoryCluster) -> some View {
        let isExpanded = store.expandedClusterIDs.contains(cluster.clusterId)
        let members = store.clusterMembers(for: cluster)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(ClassicMotion.feedback(reduceMotion: reduceMotion)) {
                        store.toggleClusterExpanded(cluster.clusterId)
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isExpanded ? "chevron.up" : "square.stack.3d.up")
                            .font(.system(size: 10, weight: .semibold))
                        Text("\(cluster.memberIds.count) sources")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(palette.badgeText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.badgeBackground, in: Capsule())
                }
                .buttonStyle(.plain)

                if !cluster.divergenceNote.isEmpty {
                    Text("Differs: \(cluster.divergenceNote)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(hex: 0xB87314))
                        .lineLimit(1)
                }
                Spacer()
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(members) { member in
                        HStack(spacing: 8) {
                            FeedFaviconView(feedId: member.feedId, fallbackTitle: member.sourceTitle, size: 14)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(member.sourceTitle)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(palette.metadata)
                                Text(member.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(palette.titleUnread)
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                store.openArticle(member, within: members)
                            }
                            Spacer()
                            if member.id != cluster.primaryArticleId {
                                Button("Split") {
                                    store.splitFromCluster(cluster: cluster, articleId: member.id)
                                }
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
        .background(palette.cardBackground)
    }

    // MARK: - Title-Only (High-Density Classic List)

    private var titleOnlyBody: some View {
        HStack(alignment: .top, spacing: 10) {
            // Classic unread green indicator bar
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(entry.isUnread ? palette.accent : Color.clear)
                .frame(width: 3, height: compact ? 28 : 34)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: compact ? 3 : 4) {
                Text(entry.title)
                    .font(.system(size: isDuoCover ? 13.5 : (compact ? 14.5 : 16), weight: entry.isUnread ? .semibold : .regular))
                    .foregroundStyle(entry.isUnread ? palette.titleUnread : palette.titleRead)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)

                metadataStrip
            }

            if entry.starred {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.accent)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, isDuoCover ? 12 : 14)
        .padding(.vertical, isDuoCover ? (compact ? 7 : 10) : (compact ? 9 : 13))
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.5)
                .padding(.leading, isDuoCover ? 25 : 27)
        }
    }

    // MARK: - Magazine (Thumbnail + Headline + Snippet)

    private var magazineRowLabel: String? {
        if hideSourceName {
            if entry.isExternalAggregatorLink, let host = entry.displayHost {
                return host
            }
            return nil
        }
        return entry.sourceTitle.uppercased()
    }

    private var magazineBody: some View {
        let label = magazineRowLabel
        let editorialSummary = HTMLContentParser.extractEditorialSummary(
            html: entry.content,
            title: entry.title,
            maxLength: 220
        )
        let summaryOrSnippet = ytSummary?.summary.isEmpty == false ? (ytSummary?.summary ?? "") : editorialSummary
        let hasThumb = entry.youtubeVideoID != nil || store.heroImageURL(for: entry) != nil

        return VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            HStack(spacing: 5) {
                if entry.isUnread {
                    Circle()
                        .fill(palette.accent)
                        .frame(width: 5.5, height: 5.5)
                }
                if let label {
                    Text(label)
                        .font(.system(size: 10.5, weight: hideSourceName ? .semibold : .bold))
                        .tracking(hideSourceName ? 0.1 : 0.35)
                        .foregroundStyle(entry.isUnread ? (hideSourceName ? palette.metadata : palette.accent) : palette.metadata)
                        .lineLimit(1)
                } else if !entry.author.isEmpty && entry.author.caseInsensitiveCompare(entry.sourceTitle) != .orderedSame {
                    Text(entry.author)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.metadata)
                        .lineLimit(1)
                } else if let dur = ytSummary?.durationLabel {
                    Text(dur)
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                } else {
                    Text("\(entry.effectiveReadingTimeMinutes)m read")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                }
                Spacer(minLength: 4)
                Text(entry.relativeAgeString())
                    .font(.system(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadata)
                if entry.starred {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.accent)
                }
            }

            // Full-width headline above [summary | thumbnail] prevents mid-word cutoffs on narrow Duo.
            Text(entry.title)
                .font(isDuoCover ? .system(size: 13.5, weight: .semibold) : ClassicTypography.cardHeadline(compact: compact))
                .foregroundStyle(entry.isUnread ? palette.titleUnread : palette.titleRead)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !summaryOrSnippet.isEmpty || hasThumb {
                HStack(alignment: .top, spacing: isDuoCover ? 10 : 12) {
                    if !summaryOrSnippet.isEmpty {
                        Text(summaryOrSnippet)
                            .font(.system(size: isDuoCover ? 12 : (compact ? 12.5 : 13.5)))
                            .foregroundStyle(entry.isUnread ? palette.snippet : palette.titleRead.opacity(0.85))
                            .lineLimit(entry.isYouTubeVideo ? 3 : 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Spacer(minLength: 0)
                    }

                    if let vid = entry.youtubeVideoID, let thumb = YouTubeURLParser.thumbnailURL(videoID: vid) {
                        ZStack(alignment: .bottomTrailing) {
                            CachedAsyncImage(url: thumb, contentMode: .fill, cornerRadius: 7)
                                .frame(width: isDuoCover ? 76 : (compact ? 92 : 108), height: isDuoCover ? 44 : (compact ? 54 : 64))
                                .clipped()
                            if let dur = ytSummary?.durationLabel {
                                Text(dur)
                                    .font(.system(size: 9.5, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    .padding(4)
                            }
                        }
                    } else if let hero = store.heroImageURL(for: entry) {
                        CachedAsyncImage(url: hero, contentMode: .fill, cornerRadius: 7)
                            .frame(width: isDuoCover ? 50 : (compact ? 60 : 72), height: isDuoCover ? 50 : (compact ? 60 : 72))
                            .clipped()
                            .opacity(entry.isUnread ? 1.0 : 0.6)
                    }
                }
            }
        }
        .padding(.horizontal, ClassicLayout.pageMargin(isNarrow: isDuoCover))
        .padding(.vertical, isDuoCover ? (compact ? 9 : 12) : (compact ? 10 : 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.5)
                .padding(.leading, ClassicLayout.pageMargin(isNarrow: isDuoCover))
        }
    }

    // MARK: - Cards (Visual Magazine Cards)

    private var cardBody: some View {
        let cardHeaderLabel: String = {
            if hideSourceName, entry.isExternalAggregatorLink, let host = entry.displayHost {
                return host
            }
            return entry.sourceTitle
        }()
        return VStack(alignment: .leading, spacing: 0) {
            if let hero = store.heroImageURL(for: entry) {
                CachedAsyncImage(url: hero, contentMode: .fill, cornerRadius: 0)
                    .frame(height: isDuoCover ? (compact ? 116 : 148) : (compact ? 148 : 184))
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .opacity(entry.isUnread ? 1.0 : 0.65)
            } else {
                LinearGradient(
                    colors: [palette.accent, palette.accent.opacity(0.45)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(height: 4)
                .frame(maxWidth: .infinity)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if !hideSourceName {
                        FeedFaviconView(feedId: entry.feedId, fallbackTitle: entry.sourceTitle, size: 15)
                    } else if entry.isUnread {
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 6, height: 6)
                    }
                    Text(cardHeaderLabel)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(entry.isUnread ? (hideSourceName ? palette.metadata : palette.accent) : palette.metadata)
                        .lineLimit(1)
                    Spacer()
                    Text(entry.relativeAgeString())
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                    if entry.starred {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.accent)
                    }
                }

                Text(entry.title)
                    .font(.system(size: compact ? 16.5 : 18, weight: .bold))
                    .foregroundStyle(entry.isUnread ? palette.titleUnread : palette.titleRead)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)

                let snippet = HTMLContentParser.extractEditorialSummary(
                    html: entry.content,
                    title: entry.title,
                    maxLength: 220
                )
                if !snippet.isEmpty {
                    Text(snippet)
                        .font(.system(size: 13.5))
                        .foregroundStyle(palette.snippet)
                        .lineLimit(2)
                }
            }
            .padding(ClassicLayout.cardInset(isCompact: false))
        }
        .background(palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.75)
        }
        .shadow(color: Color.black.opacity(palette.isDark ? 0.25 : 0.05), radius: 6, y: 2)
    }

    // MARK: - Full Articles Inline Preview

    private var fullArticleInlineBody: some View {
        let blocks = HTMLContentParser.parseArticleBlocks(html: entry.content, baseURL: URL(string: entry.url))
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    FeedFaviconView(feedId: entry.feedId, fallbackTitle: entry.sourceTitle, size: 16)
                    Text(entry.sourceTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.accent)
                    Text("· \(entry.relativeAgeString()) · \(entry.effectiveReadingTimeMinutes) min")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                }
                Text(entry.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(palette.titleUnread)
                if !entry.author.isEmpty {
                    Text("by \(entry.author)")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.metadata)
                }
            }

            ForEach(blocks.prefix(10)) { block in
                ArticleBlockView(block: block, onImageTap: nil)
            }

            if let onOpenWebsite {
                Button(action: onOpenWebsite) {
                    Text("VISIT WEBSITE")
                        .font(.system(size: 12.5, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(palette.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(palette.accent.opacity(0.6), lineWidth: 1)
                        }
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, ClassicLayout.pageMargin(isNarrow: false))
        .padding(.vertical, ClassicSpace.md)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.hairline).frame(height: 1)
        }
    }

    private var metadataStrip: some View {
        HStack(spacing: 5) {
            if hideSourceName {
                if entry.isExternalAggregatorLink, let host = entry.displayHost {
                    Text(host)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.metadata)
                        .lineLimit(1)
                    Text("·")
                        .foregroundStyle(palette.metadata.opacity(0.6))
                }
            } else {
                FeedFaviconView(feedId: entry.feedId, fallbackTitle: entry.sourceTitle, size: 13)
                Text(entry.sourceTitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.metadata)
                    .lineLimit(1)
                Text("·")
                    .foregroundStyle(palette.metadata.opacity(0.6))
            }
            Text(entry.relativeAgeString())
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(palette.metadata)
            if !isDuoCover || !entry.isExternalAggregatorLink {
                Text("·")
                    .foregroundStyle(palette.metadata.opacity(0.6))
                Text("\(entry.effectiveReadingTimeMinutes)m read")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadata)
            }
            Spacer()
        }
    }
}

struct TodayHeroCarousel: View {
    let entries: [RSSEntry]
    let onTap: (RSSEntry) -> Void

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @State private var index: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("TOP STORIES")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(palette.accent)
                Spacer()
                HStack(spacing: 5) {
                    ForEach(entries.indices, id: \.self) { i in
                        Circle()
                            .fill(i == index ? palette.accent : palette.hairline)
                            .frame(width: 6, height: 6)
                    }
                }
            }
            .padding(.horizontal, 14)

            #if os(iOS)
            TabView(selection: $index) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                    heroCard(entry)
                        .padding(.horizontal, 14)
                        .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 196)
            #else
            if entries.indices.contains(index) {
                heroCard(entries[index])
                    .padding(.horizontal, 14)
                    .frame(height: 196)
                    .overlay(alignment: .trailing) {
                        if entries.count > 1 {
                            Button {
                                withAnimation { index = (index + 1) % entries.count }
                            } label: {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 30, height: 30)
                                    .background(Color.black.opacity(0.45), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 22)
                        }
                    }
            }
            #endif
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func heroCard(_ entry: RSSEntry) -> some View {
        ZStack(alignment: .bottomLeading) {
            CachedAsyncImage(url: store.heroImageURL(for: entry), contentMode: .fill, cornerRadius: 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            LinearGradient(
                colors: [.clear, Color.black.opacity(0.78)],
                startPoint: .center,
                endPoint: .bottom
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.sourceTitle.uppercased())
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Color(hex: 0x62E280))
                Text(entry.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
            .padding(14)
        }
        .frame(height: 196)
        .contentShape(Rectangle())
        .onTapGesture {
            onTap(entry)
        }
    }
}
