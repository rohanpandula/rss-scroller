import RSSScrollerCore
import SwiftUI

/// Renders dynamically sized big editorial panels with rich summaries whenever an overview
/// contains 1–6 stories, filling the viewport cleanly instead of leaving sparse rows.
struct AdaptiveOverviewPanelsView: View {
    let entries: [RSSEntry]
    var availableHeight: CGFloat? = nil
    var availableWidth: CGFloat? = nil
    var hasFooterStrip: Bool = true
    var headerLabel: String = "OVERVIEW"
    let onTap: (RSSEntry) -> Void
    let onDigDeeper: (RSSEntry) -> Void
    var sectionSlices: [PageChunker.SectionSlice] = []
    var onMarkPageRead: (() -> Void)? = nil
    var onMarkAboveRead: ((RSSEntry) -> Void)? = nil
    var onFetchFullText: ((RSSEntry) -> Void)? = nil
    var onOpenBrowser: ((RSSEntry) -> Void)? = nil
    var trackScrollAutoMarkRead: Bool = false

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics

    var body: some View {
        let w = Double(availableWidth ?? CGFloat(metrics.width))
        let h = Double(availableHeight ?? CGFloat(max(520, metrics.height - 140)))
        let layout = PageChunker.overviewPanelLayout(
            count: entries.count,
            viewportWidth: w,
            viewportHeight: h,
            hasFooterStrip: hasFooterStrip,
            avoidCenterCrease: metrics.formFactor == .duoUnfolded
        )
        let isNarrow = w < 385.0
        let sp = CGFloat(layout.spacing)

        VStack(alignment: .leading, spacing: sp) {
            headerStrip(isNarrow: isNarrow)

            if layout.hasFullWidthLead, let lead = entries.first {
                let leadUseTopHero = layout.usesTopHeroImage && CGFloat(layout.leadHeight) >= 185
                wrappedPanel(entry: lead) {
                    panelCard(
                        lead,
                        height: CGFloat(layout.leadHeight),
                        titleLines: layout.leadTitleLines,
                        summaryLines: layout.leadSummaryLines,
                        useTopHero: leadUseTopHero,
                        isLead: leadUseTopHero
                    )
                }

                let rest = Array(entries.dropFirst())
                let gridColSpacing: CGFloat = (layout.gridColumns == 2 && metrics.formFactor == .duoUnfolded)
                    ? CGFloat(metrics.hingeGutterWidth)
                    : sp
                if layout.gridColumns > 1 {
                    let cols = Array(repeating: GridItem(.flexible(), spacing: gridColSpacing), count: layout.gridColumns)
                    LazyVGrid(columns: cols, spacing: sp) {
                        ForEach(rest) { entry in
                            wrappedPanel(entry: entry) {
                                panelCard(
                                    entry,
                                    height: CGFloat(layout.cardHeight),
                                    titleLines: layout.cardTitleLines,
                                    summaryLines: layout.cardSummaryLines,
                                    useTopHero: layout.usesTopHeroImage,
                                    isLead: false
                                )
                            }
                        }
                    }
                } else {
                    VStack(spacing: sp) {
                        ForEach(rest) { entry in
                            wrappedPanel(entry: entry) {
                                panelCard(
                                    entry,
                                    height: CGFloat(layout.cardHeight),
                                    titleLines: layout.cardTitleLines,
                                    summaryLines: layout.cardSummaryLines,
                                    useTopHero: false,
                                    isLead: false
                                )
                            }
                        }
                    }
                }
            } else if layout.gridColumns > 1 {
                let gridColSpacing: CGFloat = (layout.gridColumns == 2 && metrics.formFactor == .duoUnfolded)
                    ? CGFloat(metrics.hingeGutterWidth)
                    : sp
                let cols = Array(repeating: GridItem(.flexible(), spacing: gridColSpacing), count: layout.gridColumns)
                LazyVGrid(columns: cols, spacing: sp) {
                    ForEach(entries) { entry in
                        wrappedPanel(entry: entry) {
                            panelCard(
                                entry,
                                height: CGFloat(layout.cardHeight),
                                titleLines: layout.cardTitleLines,
                                summaryLines: layout.cardSummaryLines,
                                useTopHero: layout.usesTopHeroImage,
                                isLead: entries.count <= 2
                            )
                        }
                    }
                }
            } else {
                VStack(spacing: sp) {
                    ForEach(entries) { entry in
                        wrappedPanel(entry: entry) {
                            panelCard(
                                entry,
                                height: CGFloat(layout.cardHeight),
                                titleLines: layout.cardTitleLines,
                                summaryLines: layout.cardSummaryLines,
                                useTopHero: layout.usesTopHeroImage,
                                isLead: entries.count == 1
                            )
                        }
                    }
                }
            }
        }
        .padding(.horizontal, ClassicLayout.pageMargin(isNarrow: isNarrow))
        .padding(.top, isNarrow ? 6 : 10)
        .padding(.bottom, isNarrow ? 4 : 6)
        .background(palette.background)
        .clipped()
    }

    @ViewBuilder
    private func wrappedPanel<Card: View>(entry: RSSEntry, @ViewBuilder card: () -> Card) -> some View {
        let base: AnyView = {
            if let onMarkPageRead {
                return AnyView(
                    SwipeableArticleRow(
                        entry: entry,
                        onTap: { onTap(entry) },
                        onMarkPageRead: onMarkPageRead,
                        onMarkAboveRead: { onMarkAboveRead?(entry) },
                        onFetchFullText: {
                            if let onFetchFullText {
                                onFetchFullText(entry)
                            } else {
                                Task {
                                    _ = await store.fetchFullContent(for: entry.id)
                                    onTap(entry)
                                }
                            }
                        },
                        onOpenBrowser: {
                            if let onOpenBrowser {
                                onOpenBrowser(entry)
                            } else if let url = URL(string: entry.url) {
                                if entry.isUnread { store.setEntriesStatus([entry.id], status: .read) }
                                store.directBrowserURL = url
                            }
                        },
                        content: card
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                )
            }
            return AnyView(
                CoverSwipeCard(
                    entry: entry,
                    onTap: { onTap(entry) },
                    onDigDeeper: { onDigDeeper(entry) },
                    content: card
                )
            )
        }()

        if trackScrollAutoMarkRead {
            base.onGeometryChange(for: Bool.self) { geometry in
                geometry.frame(in: .scrollView).maxY <= 0
            } action: { wasAbove, isAbove in
                guard !wasAbove && isAbove,
                      store.preferences.autoMarkReadOnScroll,
                      store.currentDestination != .readLater,
                      entry.isUnread else { return }
                store.setEntriesStatus([entry.id], status: .read)
            }
        } else {
            base
        }
    }

    private func headerStrip(isNarrow: Bool) -> some View {
        HStack(spacing: 8) {
            if sectionSlices.count == 1, let slice = sectionSlices.first {
                Text(slice.section.title.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.85)
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
                if slice.section.isTopic {
                    Text("TOPIC")
                        .font(.system(size: 8.5, weight: .heavy))
                        .tracking(0.4)
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(palette.accentSoft, in: Capsule())
                }
                if slice.isCappedPreview {
                    Text("Top \(slice.entries.count)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                } else {
                    Text("\(slice.section.entries.count) \(slice.section.entries.count == 1 ? "story" : "stories")")
                        .font(.system(size: 10.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                    if slice.pageCount > 1 {
                        Text("· \(slice.pageIndex + 1)/\(slice.pageCount)")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(palette.metadata)
                    }
                }
                Spacer(minLength: 4)
                Button {
                    store.selectDestination(slice.section.destination)
                } label: {
                    HStack(spacing: 3) {
                        Text(slice.isCappedPreview ? "All \(slice.section.entries.count)" : "Open")
                        Image(systemName: "arrow.right")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.accent)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -8)
            } else if sectionSlices.count > 1 {
                Text("\(sectionSlices.count) SOURCES")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.95)
                    .foregroundStyle(palette.accent)
                Text("\(entries.count) \(entries.count == 1 ? "story" : "stories")")
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadata)
                Spacer(minLength: 4)
                Menu {
                    ForEach(sectionSlices) { slice in
                        let tag = slice.section.isTopic ? " (Topic)" : ""
                        Button {
                            store.selectDestination(slice.section.destination)
                        } label: {
                            Label(
                                "\(slice.section.title)\(tag) (\(slice.section.entries.count))",
                                systemImage: slice.section.isTopic ? "rectangle.3.group" : "arrow.right.circle"
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text("Open")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.accent)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
                }
                .plainMenuChrome()
                .padding(.vertical, -8)
            } else {
                Text(headerLabel)
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.95)
                    .foregroundStyle(palette.accent)
                Text("\(entries.count) \(entries.count == 1 ? "story" : "stories")")
                    .font(.system(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadata)
                Spacer()
                if onMarkPageRead == nil {
                    Text(isNarrow ? "← source" : "← swipe panel for source")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.metadata)
                }
            }
        }
    }

    private var hideRepeatedSourceName: Bool {
        (sectionSlices.count == 1 && !(sectionSlices[0].section.isTopic))
            || store.currentDestination.feedId != nil
    }

    private func panelMetaLabel(for entry: RSSEntry) -> String {
        if hideRepeatedSourceName {
            if entry.isExternalAggregatorLink, let host = entry.displayHost, !host.isEmpty {
                return host
            }
            if !entry.author.isEmpty && entry.author.caseInsensitiveCompare(entry.sourceTitle) != .orderedSame {
                return entry.author
            }
            return "\(entry.effectiveReadingTimeMinutes)m read"
        }
        return entry.sourceTitle.uppercased()
    }

    private func summaryText(for entry: RSSEntry, maxLength: Int) -> String {
        if let vid = entry.youtubeVideoID,
           let yt = store.youtubeSummaries[vid]?.summary,
           !yt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return yt
        }
        let editorial = HTMLContentParser.extractEditorialSummary(
            html: entry.content,
            title: entry.title,
            maxLength: maxLength
        )
        if !editorial.isEmpty { return editorial }

        // Avoid falling back to filler text when a single tweet already fits in its headline.
        if entry.isXPost && !entry.isXCluster {
            return ""
        }

        if let reason = store.triageScores[entry.id]?.reason,
           !reason.isEmpty,
           !reason.localizedCaseInsensitiveContains("snapshot") {
            return reason
        }
        if let host = entry.displayHost, !host.isEmpty {
            return "Discussion on \(entry.sourceTitle) · \(host)"
        }
        return "\(entry.effectiveReadingTimeMinutes) min read on \(entry.sourceTitle)"
    }

    @ViewBuilder
    private func panelCard(
        _ entry: RSSEntry,
        height: CGFloat,
        titleLines: Int,
        summaryLines: Int,
        useTopHero: Bool,
        isLead: Bool
    ) -> some View {
        let cluster = store.preferences.dedupeEnabled ? store.cluster(containing: entry.id) : nil
        let ytSummary = entry.youtubeVideoID.flatMap { store.youtubeSummaries[$0] }
        let mediaURL = store.heroImageURL(for: entry)
        let prediction = store.triageScores[entry.id]
        let summaryBudget = max(240, max(summaryLines, Int(height / 24)) * 88)
        let summary = summaryText(for: entry, maxLength: summaryBudget)

        Group {
            if useTopHero {
                showcasePanel(
                    entry: entry,
                    height: height,
                    titleLines: titleLines,
                    summaryLines: summaryLines,
                    summary: summary,
                    mediaURL: mediaURL,
                    cluster: cluster,
                    ytSummary: ytSummary,
                    prediction: prediction,
                    isLead: isLead
                )
            } else {
                horizontalPanel(
                    entry: entry,
                    height: height,
                    titleLines: titleLines,
                    summaryLines: summaryLines,
                    summary: summary,
                    mediaURL: mediaURL,
                    cluster: cluster,
                    ytSummary: ytSummary
                )
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.hairline.opacity(0.95), lineWidth: 0.75)
        }
        .opacity(entry.isUnread ? 1.0 : 0.78)
    }

    private func showcasePanel(
        entry: RSSEntry,
        height: CGFloat,
        titleLines: Int,
        summaryLines: Int,
        summary: String,
        mediaURL: URL?,
        cluster: StoryCluster?,
        ytSummary: YouTubeSummary?,
        prediction: TriagePrediction?,
        isLead: Bool
    ) -> some View {
        let imageHeight: CGFloat = mediaURL != nil
            ? min(height * 0.38, max(72, height - (isLead ? 132 : 118)))
            : 0
        let headlineSize: CGFloat = isLead && height >= 260 ? 19 : (height >= 210 ? 16.5 : 14.5)
        let summarySize: CGFloat = height >= 260 ? 14 : (height >= 200 ? 13 : 12.25)
        let remainingForSummary = height - imageHeight - 114 - (CGFloat(max(4, titleLines)) * headlineSize * 0.88)
        let dynamicSummaryLines = max(summaryLines, Int(floor(max(36, remainingForSummary) / (summarySize * 1.38))))

        return VStack(alignment: .leading, spacing: 0) {
            if let mediaURL {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: imageHeight)
                    .overlay {
                        CachedAsyncImage(url: mediaURL, contentMode: .fill, cornerRadius: 0)
                            .allowsHitTesting(false)
                    }
                    .overlay(alignment: .bottom) {
                        LinearGradient(
                            colors: [Color.clear, Color.black.opacity(0.32)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 6) {
                            if (prediction?.score ?? 0) >= 75 && isLead {
                                Text("MUST READ")
                                    .font(.system(size: 9, weight: .heavy))
                                    .tracking(0.6)
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(palette.accent, in: Capsule())
                            }
                            if let cluster, cluster.memberIds.count >= 2 {
                                Text("\(cluster.memberIds.count) sources")
                                    .font(.system(size: 9, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2.5)
                                    .background(Color.black.opacity(0.6), in: Capsule())
                            }
                            Spacer()
                            if let dur = ytSummary?.durationLabel {
                                Text(dur)
                                    .font(.system(size: 9, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                        }
                        .padding(8)
                    }
                    .clipped()
            } else {
                LinearGradient(
                    colors: [palette.accent, palette.accent.opacity(0.38)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(height: 3.5)
                .frame(maxWidth: .infinity)
            }

            VStack(alignment: .leading, spacing: height >= 200 ? 6 : 4) {
                let metaLabel = panelMetaLabel(for: entry)
                HStack(spacing: 5) {
                    if !hideRepeatedSourceName {
                        FeedFaviconView(feedId: entry.feedId, fallbackTitle: entry.sourceTitle, size: 13)
                    } else if entry.isUnread {
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 5.5, height: 5.5)
                    }
                    Text(metaLabel)
                        .font(.system(size: 9.5, weight: hideRepeatedSourceName ? .semibold : .bold))
                        .tracking(hideRepeatedSourceName ? 0.1 : 0.4)
                        .foregroundStyle(entry.isUnread ? (hideRepeatedSourceName ? palette.metadata : palette.accent) : palette.metadata)
                        .lineLimit(1)
                    Text("· \(entry.relativeAgeString())")
                        .font(.system(size: 9.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                    if !entry.isYouTubeVideo && !hideRepeatedSourceName {
                        Text("· \(entry.effectiveReadingTimeMinutes)m")
                            .font(.system(size: 9.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(palette.metadata)
                    }
                    Spacer(minLength: 0)
                    if entry.starred {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(palette.accent)
                    }
                }

                Text(isLead && titleLines >= 3 ? HeadlineBalancer.balanceForEditorialDisplay(entry.title) : entry.title)
                    .font(.system(size: headlineSize, weight: .bold))
                    .foregroundStyle(entry.isUnread ? palette.titleUnread : palette.titleRead)
                    .lineLimit(max(4, titleLines))
                    .minimumScaleFactor(0.88)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(2)
                    .accessibilityLabel(entry.title)

                if !summary.isEmpty {
                    Text(summary)
                        .font(.system(size: summarySize))
                        .foregroundStyle(palette.snippet)
                        .lineSpacing(height >= 220 ? 2.5 : 1.5)
                        .lineLimit(dynamicSummaryLines)
                        .truncationMode(.tail)
                        .layoutPriority(0)
                }

                Spacer(minLength: 0)

                if height >= 240,
                   let reason = prediction?.reason,
                   !reason.isEmpty,
                   !reason.localizedCaseInsensitiveContains("snapshot"),
                   reason != summary {
                    Text(reason)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.accentSoft, in: Capsule())
                }
            }
            .padding(ClassicLayout.cardInset(isCompact: height < 200))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func horizontalPanel(
        entry: RSSEntry,
        height: CGFloat,
        titleLines: Int,
        summaryLines: Int,
        summary: String,
        mediaURL: URL?,
        cluster: StoryCluster?,
        ytSummary: YouTubeSummary?
    ) -> some View {
        let isUltraCompact = height < 90
        let isRoomyPanel = height >= 120
        let thumbDim: CGFloat = isRoomyPanel
            ? min(64, max(50, height - 74))
            : min(50, max(40, height - 48))
        let effectiveTitleLines = isUltraCompact ? 3 : max(4, titleLines)
        let summaryBudgetLines = max(1, min(isRoomyPanel ? 4 : 2, summaryLines))
        let metaLabel = panelMetaLabel(for: entry)

        return VStack(alignment: .leading, spacing: isUltraCompact ? 4 : 6) {
            HStack(spacing: 4) {
                if entry.isUnread {
                    Circle()
                        .fill(palette.accent)
                        .frame(width: 5, height: 5)
                }
                Text(metaLabel)
                    .font(.system(size: isUltraCompact ? 9 : 9.5, weight: hideRepeatedSourceName ? .semibold : .bold))
                    .tracking(hideRepeatedSourceName ? 0.1 : 0.35)
                    .foregroundStyle(entry.isUnread ? (hideRepeatedSourceName ? palette.metadata : palette.accent) : palette.metadata)
                    .lineLimit(1)
                Text("· \(entry.relativeAgeString())")
                    .font(.system(size: isUltraCompact ? 9 : 9.5))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadata)
                if let cluster, cluster.memberIds.count >= 2 {
                    Text("· \(cluster.memberIds.count)")
                        .font(.system(size: 9, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(palette.badgeText)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(palette.badgeBackground, in: Capsule())
                }
                Spacer(minLength: 0)
                if entry.starred {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(palette.accent)
                }
            }

            // Full-width headline above [summary | thumbnail] so titles never truncate next to photos.
            Text(entry.title)
                .font(.system(size: isUltraCompact ? 12.25 : (isRoomyPanel ? 14.25 : 13.25), weight: .bold))
                .foregroundStyle(entry.isUnread ? palette.titleUnread : palette.titleRead)
                .lineLimit(effectiveTitleLines)
                .minimumScaleFactor(0.86)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(2)

            if !summary.isEmpty || mediaURL != nil {
                HStack(alignment: .top, spacing: ClassicSpace.sm) {
                    if !summary.isEmpty && summaryLines > 0 {
                        Text(summary)
                            .font(.system(size: isUltraCompact ? 11 : (isRoomyPanel ? 12.25 : 11.75)))
                            .foregroundStyle(palette.snippet)
                            .lineSpacing(isRoomyPanel ? 1.8 : 1.0)
                            .lineLimit(summaryBudgetLines)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .layoutPriority(0)
                    } else {
                        Spacer(minLength: 0)
                    }

                    if let mediaURL {
                        Color.clear
                            .frame(width: thumbDim, height: thumbDim)
                            .overlay {
                                CachedAsyncImage(url: mediaURL, contentMode: .fill, cornerRadius: 8)
                                    .allowsHitTesting(false)
                            }
                            .overlay(alignment: .bottomTrailing) {
                                if let dur = ytSummary?.durationLabel {
                                    Text(dur)
                                        .font(.system(size: 8.5, weight: .bold))
                                        .monospacedDigit()
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 3)
                                        .padding(.vertical, 1)
                                        .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                                        .padding(2)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, ClassicLayout.cardInset(isCompact: isUltraCompact))
        .padding(.vertical, isUltraCompact ? 7 : ClassicSpace.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
