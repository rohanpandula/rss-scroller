import RSSScrollerCore
import SwiftUI

/// Classic Magazine Front Cover: 1 AI-ranked Lead Hero + Top 4 Stories.
/// - Closed iPhone Duo / narrow (< 385pt): renders a full-width 4-row editorial block with compact
///   right thumbnails so headlines never truncate aggressively.
/// - Unfolded Duo / standard wide iPhone / iPad / Mac: renders the classic 2x2 grid with full-bleed
///   scrim cards so 4-line headlines remain crisp and readable.
struct MagazineCoverView: View {
    let cover: PageChunker.MagazineCoverSplit
    var availableHeight: CGFloat? = nil
    var availableWidth: CGFloat? = nil
    var totalPages: Int = 1
    let onTap: (RSSEntry) -> Void
    let onDigDeeper: (RSSEntry) -> Void

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics

    private var isClosedOrNarrow: Bool {
        let w = availableWidth ?? CGFloat(metrics.width)
        return metrics.formFactor == .duoCover || w < 385
    }

    private var heroHeight: CGFloat {
        if isClosedOrNarrow {
            guard let h = availableHeight else { return 168 }
            // header(~18) + footer(~16) + top/bot pad(10) + VStack gaps(3*6=18) + row gaps(3*5=15) = 77
            let contentBudget = max(250, h - 78)
            return min(184, max(142, floor(contentBudget * 0.36)))
        }
        guard let h = availableHeight else { return 236 }
        let usable = max(240, h - 94)
        return min(264, max(124, floor(usable * 0.44)))
    }

    private var stackedRowHeight: CGFloat {
        guard let h = availableHeight else { return 68 }
        let contentBudget = max(250, h - 78)
        return min(80, max(56, floor((contentBudget - heroHeight) / 4)))
    }

    private var tileHeight: CGFloat {
        guard let h = availableHeight else { return 168 }
        let usable = max(240, h - 94)
        return min(192, max(106, floor((usable - heroHeight) / 2)))
    }

    var body: some View {
        if let lead = cover.lead {
            VStack(alignment: .leading, spacing: isClosedOrNarrow ? 6 : 10) {
                headerStrip

                CoverSwipeCard(
                    entry: lead,
                    onTap: { onTap(lead) },
                    onDigDeeper: { onDigDeeper(lead) }
                ) {
                    leadHeroCard(lead)
                }

                if isClosedOrNarrow {
                    VStack(spacing: 5) {
                        ForEach(cover.topFour) { entry in
                            CoverSwipeCard(
                                entry: entry,
                                onTap: { onTap(entry) },
                                onDigDeeper: { onDigDeeper(entry) }
                            ) {
                                compactEditorialRow(entry)
                            }
                        }
                    }
                } else {
                    let gridColSpacing: CGFloat = metrics.formFactor == .duoUnfolded
                        ? CGFloat(metrics.hingeGutterWidth)
                        : 12
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: gridColSpacing),
                            GridItem(.flexible(), spacing: gridColSpacing)
                        ],
                        spacing: 10
                    ) {
                        ForEach(cover.topFour) { entry in
                            CoverSwipeCard(
                                entry: entry,
                                onTap: { onTap(entry) },
                                onDigDeeper: { onDigDeeper(entry) }
                            ) {
                                topFourTile(entry)
                            }
                        }
                    }
                }

                footerHint
            }
            .padding(.horizontal, ClassicLayout.pageMargin(isNarrow: isClosedOrNarrow))
            .padding(.top, isClosedOrNarrow ? 6 : 10)
            .padding(.bottom, isClosedOrNarrow ? 4 : 6)
            .background(palette.background)
            .clipped()
        }
    }

    private var headerStrip: some View {
        HStack(spacing: 8) {
            Text("TOP STORIES")
                .font(.system(size: 11, weight: .bold))
                .tracking(0.95)
                .foregroundStyle(palette.accent)
            if store.aiConnected {
                Text("AI ranked")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.metadata)
            }
            Spacer()
            Text(isClosedOrNarrow ? "← source" : "← swipe card for source")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(palette.metadata)
        }
    }

    private var footerHint: some View {
        HStack(spacing: 6) {
            if totalPages > 1 {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(palette.accent)
                Text("Swipe up or tap page below for \(totalPages - 1) more \(totalPages - 1 == 1 ? "page" : "pages")")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.metadata)
            }
            Spacer()
        }
        .padding(.top, 1)
    }

    private func leadHeroCard(_ entry: RSSEntry) -> some View {
        let prediction = store.triageScores[entry.id]
        let cluster = store.preferences.dedupeEnabled ? store.cluster(containing: entry.id) : nil
        let ytSummary = entry.youtubeVideoID.flatMap { store.youtubeSummaries[$0] }
        let mediaURL = store.heroImageURL(for: entry)

        return Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: heroHeight)
            .overlay {
                if let mediaURL {
                    CachedAsyncImage(url: mediaURL, contentMode: .fill, cornerRadius: 0)
                        .allowsHitTesting(false)
                } else {
                    LinearGradient(
                        colors: [palette.accent.opacity(0.32), palette.elevatedBackground],
                        startPoint: .topTrailing,
                        endPoint: .bottomLeading
                    )
                }
            }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.18), location: 0.0),
                        .init(color: Color.black.opacity(0.56), location: 0.48),
                        .init(color: Color.black.opacity(0.90), location: 0.80),
                        .init(color: Color.black.opacity(0.96), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: isClosedOrNarrow ? 4 : 6) {
                    HStack(spacing: 6) {
                        Text((prediction?.score ?? 0) >= 75 ? "MUST READ" : "LEAD STORY")
                            .font(.system(size: 9.5, weight: .heavy))
                            .tracking(0.6)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(palette.accent, in: Capsule())

                        if let cluster, cluster.memberIds.count >= 2 {
                            Text("\(cluster.memberIds.count) sources")
                                .font(.system(size: 9.5, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Color.black.opacity(0.58), in: Capsule())
                        }

                        Spacer()

                        if let dur = ytSummary?.durationLabel {
                            Text(dur)
                                .font(.system(size: 9.5, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2.5)
                                .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        }
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 5) {
                        FeedFaviconView(feedId: entry.feedId, fallbackTitle: entry.sourceTitle, size: 14)
                        Text(entry.sourceTitle.uppercased())
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.5)
                            .foregroundStyle(Color(hex: 0x62E280))
                            .lineLimit(1)
                        Text("· \(entry.relativeAgeString())")
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.84))
                        Spacer()
                    }
                    .shadow(color: .black.opacity(0.55), radius: 3, y: 1)

                    Text(entry.title)
                        .font(.system(size: isClosedOrNarrow ? 14.5 : 17.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(5)
                        .minimumScaleFactor(0.84)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(2)
                        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)

                    if let reason = prediction?.reason, !reason.isEmpty, !isClosedOrNarrow {
                        Text(reason)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.86))
                            .lineLimit(1)
                            .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                    } else if !isClosedOrNarrow && !entry.snippet.isEmpty {
                        Text(entry.snippet)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(1)
                            .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                    }
                }
                .padding(isClosedOrNarrow ? 11 : 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(palette.hairline.opacity(0.9), lineWidth: 0.75)
            }
            .shadow(color: Color.black.opacity(palette.isDark ? 0.3 : 0.08), radius: 8, y: 3)
    }

    /// Full-width row layout for closed iPhone Duo cover screen: maximizes headline width & legibility.
    private func compactEditorialRow(_ entry: RSSEntry) -> some View {
        let cluster = store.preferences.dedupeEnabled ? store.cluster(containing: entry.id) : nil
        let ytSummary = entry.youtubeVideoID.flatMap { store.youtubeSummaries[$0] }
        let mediaURL = store.heroImageURL(for: entry)

        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if entry.isUnread {
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 5, height: 5)
                    }
                    Text(entry.sourceTitle.uppercased())
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.3)
                        .foregroundStyle(entry.isUnread ? palette.accent : palette.metadata)
                        .lineLimit(1)
                    Text("· \(entry.relativeAgeString())")
                        .font(.system(size: 9.5))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                    if let cluster, cluster.memberIds.count >= 2 {
                        Text("· \(cluster.memberIds.count)")
                            .font(.system(size: 9.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(palette.badgeText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(palette.badgeBackground, in: Capsule())
                    }
                    Spacer(minLength: 0)
                }

                Text(entry.title)
                    .font(.system(size: stackedRowHeight < 66 ? 11.75 : 12.25, weight: .bold))
                    .foregroundStyle(entry.isUnread ? palette.titleUnread : palette.titleRead)
                    .lineLimit(3)
                    .minimumScaleFactor(0.82)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let mediaURL {
                ZStack(alignment: .bottomTrailing) {
                    CachedAsyncImage(url: mediaURL, contentMode: .fill, cornerRadius: 7)
                        .frame(width: min(44, stackedRowHeight - 14), height: min(44, stackedRowHeight - 14))
                        .clipped()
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
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(height: stackedRowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.75)
        }
        .opacity(entry.isUnread ? 1.0 : 0.72)
    }

    /// 2x2 grid tile for unfolded Duo, standard wide iPhone, iPad, and Mac.
    /// Uses full-bleed photo + deep scrim so 4-line headlines fit cleanly without truncation.
    private func topFourTile(_ entry: RSSEntry) -> some View {
        let cluster = store.preferences.dedupeEnabled ? store.cluster(containing: entry.id) : nil
        let ytSummary = entry.youtubeVideoID.flatMap { store.youtubeSummaries[$0] }
        let mediaURL = store.heroImageURL(for: entry)

        return Group {
            if let mediaURL {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: tileHeight)
                    .overlay {
                        CachedAsyncImage(url: mediaURL, contentMode: .fill, cornerRadius: 0)
                            .allowsHitTesting(false)
                    }
                    .overlay {
                        LinearGradient(
                            colors: [
                                Color.black.opacity(0.18),
                                Color.black.opacity(0.55),
                                Color.black.opacity(0.92)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                if let cluster, cluster.memberIds.count >= 2 {
                                    Text("\(cluster.memberIds.count) sources")
                                        .font(.system(size: 9, weight: .bold))
                                        .monospacedDigit()
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.black.opacity(0.62), in: Capsule())
                                }
                                Spacer()
                                if let dur = ytSummary?.durationLabel {
                                    Text(dur)
                                        .font(.system(size: 9, weight: .bold))
                                        .monospacedDigit()
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 2)
                                        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                                }
                            }

                            Spacer(minLength: 4)

                            HStack(spacing: 4) {
                                if entry.isUnread {
                                    Circle()
                                        .fill(Color(hex: 0x62E280))
                                        .frame(width: 5, height: 5)
                                }
                                Text(entry.sourceTitle.uppercased())
                                    .font(.system(size: 9.5, weight: .bold))
                                    .tracking(0.3)
                                    .foregroundStyle(Color(hex: 0x62E280))
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                Text(entry.relativeAgeString())
                                    .font(.system(size: 9.5))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.78))
                            }

                            Text(entry.title)
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(5)
                                .minimumScaleFactor(0.84)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    }
                    .clipped()
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    LinearGradient(
                        colors: [palette.accent, palette.accent.opacity(0.45)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 4)
                    .frame(maxWidth: .infinity)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 4) {
                            if entry.isUnread {
                                Circle()
                                    .fill(palette.accent)
                                    .frame(width: 5, height: 5)
                            }
                            Text(entry.sourceTitle.uppercased())
                                .font(.system(size: 9.5, weight: .bold))
                                .tracking(0.3)
                                .foregroundStyle(entry.isUnread ? palette.accent : palette.metadata)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text(entry.relativeAgeString())
                                .font(.system(size: 9.5))
                                .monospacedDigit()
                                .foregroundStyle(palette.metadata)
                        }

                        Text(entry.title)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(entry.isUnread ? palette.titleUnread : palette.titleRead)
                            .lineLimit(5)
                            .minimumScaleFactor(0.84)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 0)

                        if let cluster, cluster.memberIds.count >= 2 {
                            Text("\(cluster.memberIds.count) sources")
                                .font(.system(size: 9.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(palette.badgeText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.badgeBackground, in: Capsule())
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .background(palette.cardBackground)
            }
        }
        .frame(height: tileHeight)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.75)
        }
        .opacity(entry.isUnread ? 1.0 : 0.72)
    }
}

/// Wraps a cover card with a left-only swipe gesture to dig deeper into its source & cluster
/// without interfering with vertical page flipping or drawer swipes.
struct CoverSwipeCard<Content: View>: View {
    let entry: RSSEntry
    let onTap: () -> Void
    let onDigDeeper: () -> Void
    let content: Content

    init(
        entry: RSSEntry,
        onTap: @escaping () -> Void,
        onDigDeeper: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.entry = entry
        self.onTap = onTap
        self.onDigDeeper = onDigDeeper
        self.content = content()
    }

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette

    @State private var offsetX: CGFloat = 0
    @State private var lockedLeft = false
    @State private var dragLockBaselineX: CGFloat = 0
    @State private var thresholdFired = false

    private let triggerDistance: CGFloat = -48

    var body: some View {
        ZStack(alignment: .trailing) {
            if offsetX < -4 {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                    Text("Source")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .background(
                    offsetX <= triggerDistance ? palette.accent : palette.metadata.opacity(0.65),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }

            content
                .offset(x: offsetX)
                .contentShape(Rectangle())
                .onTapGesture {
                    if abs(offsetX) < 4 {
                        onTap()
                    } else {
                        withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 360, damping: 32)) { offsetX = 0 }
                    }
                }
                .simultaneousGesture(leftDigGesture)
        }
        .clipped()
        .contextMenu {
            Button {
                onDigDeeper()
            } label: {
                Label("Dig Deeper into \(entry.sourceTitle)", systemImage: "arrow.right.circle")
            }
            Button {
                store.toggleBookmark(for: entry.id)
            } label: {
                Label(entry.starred ? "Remove from Read Later" : "Save for Later", systemImage: entry.starred ? "bookmark.slash" : "bookmark")
            }
            Button {
                store.toggleReadStatus(for: entry.id)
            } label: {
                Label(entry.isUnread ? "Mark as Read" : "Keep Unread", systemImage: entry.isUnread ? "checkmark.circle" : "circle.fill")
            }
            Divider()
            Button {
                store.overrideTriage(entryId: entry.id, bucket: .mustRead)
            } label: {
                Label("More Like This", systemImage: "hand.thumbsup")
            }
            Button {
                store.overrideTriage(entryId: entry.id, bucket: .skip)
            } label: {
                Label("Less Like This", systemImage: "hand.thumbsdown")
            }
            if let url = URL(string: entry.url) {
                Button {
                    if entry.isUnread { store.setEntriesStatus([entry.id], status: .read) }
                    store.directBrowserURL = url
                } label: {
                    Label("Open Website", systemImage: "safari")
                }
            }
        }
    }

    private var leftDigGesture: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if !lockedLeft {
                    guard dx < 0 && abs(dx) > abs(dy) * 1.3 else { return }
                    lockedLeft = true
                    dragLockBaselineX = dx
                }
                let adjusted = dx - dragLockBaselineX
                let clamped = max(-72, min(0, adjusted * 0.65))
                offsetX = clamped
                if clamped <= triggerDistance && !thresholdFired {
                    Haptics.actionThreshold()
                    thresholdFired = true
                }
            }
            .onEnded { value in
                let shouldOpen = lockedLeft && offsetX <= triggerDistance
                let remaining = max(40, abs(offsetX))
                let initialVelocity = min(8.0, abs(value.velocity.width) / remaining)
                lockedLeft = false
                dragLockBaselineX = 0
                thresholdFired = false
                withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 360, damping: 32, initialVelocity: initialVelocity)) {
                    offsetX = 0
                }
                if shouldOpen {
                    onDigDeeper()
                }
            }
    }
}
