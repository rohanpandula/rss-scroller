import RSSScrollerCore
import SwiftUI

/// Classic Magazine Front Cover: 1 AI-ranked Lead Hero + 2x2 Top Stories grid.
/// Swiping left on any cover card digs deeper into that story's source and related coverage.
struct MagazineCoverView: View {
    let cover: PageChunker.MagazineCoverSplit
    var availableHeight: CGFloat? = nil
    var totalPages: Int = 1
    let onTap: (RSSEntry) -> Void
    let onDigDeeper: (RSSEntry) -> Void

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette

    private var heroHeight: CGFloat {
        guard let h = availableHeight else { return 238 }
        let usable = max(240, h - 94)
        return min(268, max(118, floor(usable * 0.45)))
    }

    private var tileHeight: CGFloat {
        guard let h = availableHeight else { return 162 }
        let usable = max(240, h - 94)
        return min(186, max(94, floor((usable - heroHeight) / 2)))
    }

    private var tileImageHeight: CGFloat {
        max(62, min(104, tileHeight * 0.52))
    }

    var body: some View {
        if let lead = cover.lead {
            VStack(alignment: .leading, spacing: 10) {
                headerStrip

                CoverSwipeCard(
                    entry: lead,
                    onTap: { onTap(lead) },
                    onDigDeeper: { onDigDeeper(lead) }
                ) {
                    leadHeroCard(lead)
                }

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 10),
                        GridItem(.flexible(), spacing: 10)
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

                footerHint
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(palette.background)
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
            Text("← swipe card for source")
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
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.metadata)
            }
            Spacer()
        }
        .padding(.top, 2)
    }

    private func leadHeroCard(_ entry: RSSEntry) -> some View {
        let prediction = store.triageScores[entry.id]
        let cluster = store.preferences.dedupeEnabled ? store.cluster(containing: entry.id) : nil
        let ytSummary = entry.youtubeVideoID.flatMap { store.youtubeSummaries[$0] }
        let mediaURL = entry.youtubeVideoID.flatMap { YouTubeURLParser.thumbnailURL(videoID: $0) } ?? entry.heroImageURL

        return ZStack {
            if let mediaURL {
                CachedAsyncImage(url: mediaURL, contentMode: .fill, cornerRadius: 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [palette.accent.opacity(0.32), palette.elevatedBackground],
                    startPoint: .topTrailing,
                    endPoint: .bottomLeading
                )
            }

            LinearGradient(
                colors: [
                    Color.black.opacity(0.28),
                    Color.black.opacity(0.18),
                    Color.black.opacity(0.86)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text((prediction?.score ?? 0) >= 75 ? "MUST READ" : "LEAD STORY")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(palette.accent, in: Capsule())

                    if let cluster, cluster.memberIds.count >= 2 {
                        Text("\(cluster.memberIds.count) sources")
                            .font(.system(size: 10, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(Color.black.opacity(0.58), in: Capsule())
                    }

                    Spacer()

                    if let dur = ytSummary?.durationLabel {
                        Text(dur)
                            .font(.system(size: 10, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 4))
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    FeedFaviconView(feedId: entry.feedId, fallbackTitle: entry.sourceTitle, size: 15)
                    Text(entry.sourceTitle.uppercased())
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(Color(hex: 0x62E280))
                        .lineLimit(1)
                    Text("· \(entry.relativeAgeString())")
                        .font(.system(size: 10.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.78))
                    Spacer()
                }

                Text(entry.title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                if let reason = prediction?.reason, !reason.isEmpty {
                    Text(reason)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                } else if !entry.snippet.isEmpty {
                    Text(entry.snippet)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                }
            }
            .padding(14)
        }
        .frame(height: heroHeight)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(palette.hairline.opacity(0.9), lineWidth: 0.75)
        }
        .shadow(color: Color.black.opacity(palette.isDark ? 0.3 : 0.08), radius: 8, y: 3)
    }

    private func topFourTile(_ entry: RSSEntry) -> some View {
        let cluster = store.preferences.dedupeEnabled ? store.cluster(containing: entry.id) : nil
        let ytSummary = entry.youtubeVideoID.flatMap { store.youtubeSummaries[$0] }
        let mediaURL = entry.youtubeVideoID.flatMap { YouTubeURLParser.thumbnailURL(videoID: $0) } ?? entry.heroImageURL

        return VStack(alignment: .leading, spacing: 0) {
            if let mediaURL {
                ZStack(alignment: .bottomTrailing) {
                    CachedAsyncImage(url: mediaURL, contentMode: .fill, cornerRadius: 0)
                        .frame(height: tileImageHeight)
                        .frame(maxWidth: .infinity)
                        .clipped()
                    if let dur = ytSummary?.durationLabel {
                        Text(dur)
                            .font(.system(size: 9, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 3))
                            .padding(4)
                    }
                }
            } else {
                LinearGradient(
                    colors: [palette.accent.opacity(0.22), palette.elevatedBackground],
                    startPoint: .topTrailing,
                    endPoint: .bottomLeading
                )
                .frame(height: 18)
                .frame(maxWidth: .infinity)
            }

            VStack(alignment: .leading, spacing: 4) {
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
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(entry.isUnread ? palette.titleUnread : palette.titleRead)
                    .lineLimit(mediaURL == nil ? 4 : 2)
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
            .padding(9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(height: tileHeight)
        .frame(maxWidth: .infinity)
        .background(palette.cardBackground)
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
private struct CoverSwipeCard<Content: View>: View {
    let entry: RSSEntry
    let onTap: () -> Void
    let onDigDeeper: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette

    @State private var offsetX: CGFloat = 0
    @State private var lockedLeft = false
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

            content()
                .offset(x: offsetX)
                .contentShape(Rectangle())
                .onTapGesture {
                    if abs(offsetX) < 4 {
                        onTap()
                    } else {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) { offsetX = 0 }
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
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if !lockedLeft {
                    guard dx < 0 && abs(dx) > abs(dy) * 1.35 else { return }
                    lockedLeft = true
                }
                let clamped = max(-72, min(0, dx * 0.65))
                offsetX = clamped
                if clamped <= triggerDistance && !thresholdFired {
                    Haptics.actionThreshold()
                    thresholdFired = true
                }
            }
            .onEnded { _ in
                let shouldOpen = lockedLeft && offsetX <= triggerDistance
                lockedLeft = false
                thresholdFired = false
                withAnimation(.spring(response: 0.24, dampingFraction: 0.88)) {
                    offsetX = 0
                }
                if shouldOpen {
                    onDigDeeper()
                }
            }
    }
}
