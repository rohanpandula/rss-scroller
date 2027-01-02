import RSSScrollerCore
import SwiftUI

struct TriageDeckView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics
    @Environment(\.hasSystemVerticalBar) private var hasSystemVerticalBar
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedBucket: TriageBucket? = nil
    @State private var processedCount: Int = 0
    @State private var isProcessing = false
    @State private var programDismissAction: DeckAction? = nil
    @State private var cardUndoID: UUID?
    @State private var initialTotal: Int = 0

    var body: some View {
        let allUnread = store.triageQueue(bucket: nil)
        let bucketCounts: [TriageBucket: Int] = {
            var map: [TriageBucket: Int] = [:]
            for e in allUnread {
                let b = store.triageScores[e.id]?.bucket ?? .skim
                map[b, default: 0] += 1
            }
            return map
        }()
        let queue: [RSSEntry] = {
            guard let selectedBucket else { return allUnread }
            return allUnread.filter { (store.triageScores[$0.id]?.bucket ?? .skim) == selectedBucket }
        }()
        let skipCount = bucketCounts[.skip] ?? 0

        NavigationStack {
            VStack(spacing: 0) {
                bucketBar(allCount: allUnread.count, bucketCounts: bucketCounts)

                Divider().overlay(palette.hairline)

                if queue.isEmpty {
                    emptyState
                    if store.undoBanner != nil {
                        Button("Undo", action: undo).padding()
                    }
                } else if metrics.usesTabletopSplit, let top = queue.first {
                    VStack(spacing: 0) {
                        triageCard(entry: top)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        ZStack {
                            palette.drawerBackground
                            Rectangle().fill(palette.hairline).frame(height: 0.5)
                        }
                        .frame(height: CGFloat(max(20.0, metrics.hingeGutterWidth)))
                        bottomActionBar(for: top, queue: queue)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(palette.drawerBackground)
                    }
                } else {
                    GeometryReader { deckGeo in
                        ZStack {
                            palette.background

                            // Render top 3 cards stacked; drag state is isolated inside DraggableTriageCard
                            ForEach(Array(queue.prefix(3).enumerated()).reversed(), id: \.element.id) { idx, entry in
                                let isTop = idx == 0
                                let card = triageCard(entry: entry)
                                    .padding(.horizontal, ClassicSpace.md)
                                    .padding(.vertical, ClassicSpace.sm)
                                    .scaleEffect(1.0 - CGFloat(idx) * 0.035)
                                    .offset(y: CGFloat(idx) * 10)
                                    .opacity(isTop ? 1.0 : (idx == 1 ? 0.92 : 0.8))
                                if isTop {
                                    DraggableTriageCard(
                                        threshold: CGFloat(metrics.horizontalCardSwipeThreshold),
                                        accentColor: palette.accent,
                                        containerSize: deckGeo.size,
                                        triggeredAction: $programDismissAction,
                                        content: card,
                                        onCommit: { action in commitAction(action, on: entry) }
                                    )
                                    .id(entry.id)
                                } else {
                                    card
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if let top = queue.first, !hasSystemVerticalBar {
                        bottomActionBar(for: top, queue: queue)
                    }
                }
            }
            .disabled(isProcessing)
            .background(palette.background)
            .navigationTitle("Triage")
            .inlineNavigationBarTitle()
            .duoVerticalBarEnabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .trailingAdaptive) {
                    if skipCount > 0 {
                        Button("Clear Skip (\(skipCount))") {
                            store.clearAllSkipBucket()
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.accent)
                    }
                }
                #if os(iOS)
                if hasSystemVerticalBar, !metrics.usesTabletopSplit, let top = queue.first {
                    ToolbarItem(placement: .bottomBar) {
                        Button {
                            performAction(.save, on: top)
                        } label: {
                            Image(systemName: "bookmark.fill")
                                .foregroundStyle(palette.accent)
                        }
                        .accessibilityLabel("Save")
                    }
                    .preferDuoVerticalBar()

                    ToolbarItem(placement: .bottomBar) {
                        Button {
                            performAction(.read, on: top)
                        } label: {
                            Image(systemName: "checkmark")
                                .foregroundStyle(palette.titleUnread)
                        }
                        .accessibilityLabel("Mark read")
                    }
                    .preferDuoVerticalBar()

                    ToolbarItem(placement: .bottomBar) {
                        Button {
                            performAction(.skip, on: top)
                        } label: {
                            Image(systemName: "xmark")
                                .foregroundStyle(palette.titleUnread)
                        }
                        .accessibilityLabel("Skip")
                    }
                    .preferDuoVerticalBar()

                    ToolbarItem(placement: .bottomBar) {
                        Button {
                            store.openArticle(top, within: queue)
                        } label: {
                            Image(systemName: "doc.text")
                                .foregroundStyle(palette.titleUnread)
                        }
                        .accessibilityLabel("Open article")
                    }
                    .preferDuoVerticalBar()

                    if store.undoBanner != nil {
                        ToolbarItem(placement: .bottomBar) {
                            Button {
                                undo()
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                                    .foregroundStyle(palette.titleUnread)
                            }
                            .accessibilityLabel("Undo")
                        }
                        .preferDuoVerticalBar()
                    }
                }
                #endif
            }
            .onAppear {
                initialTotal = max(1, allUnread.count)
            }
        }
    }

    private func bucketBar(allCount: Int, bucketCounts: [TriageBucket: Int]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                bucketPill(label: "All", count: allCount, active: selectedBucket == nil) {
                    withAnimation(ClassicMotion.feedback(reduceMotion: reduceMotion)) {
                        selectedBucket = nil
                    }
                }
                ForEach(TriageBucket.allCases) { bucket in
                    bucketPill(
                        label: bucket.label,
                        count: bucketCounts[bucket] ?? 0,
                        active: selectedBucket == bucket
                    ) {
                        withAnimation(ClassicMotion.feedback(reduceMotion: reduceMotion)) {
                            selectedBucket = bucket
                        }
                    }
                }
                if processedCount > 0 {
                    Text("\(processedCount) cleared")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(palette.background)
    }

    private func bucketPill(label: String, count: Int, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: {
            programDismissAction = nil
            action()
        }) {
            HStack(spacing: 5) {
                Text(label)
                    .font(.system(size: 12.5, weight: .semibold))
                Text("\(count)")
                    .font(.system(size: 11.5, weight: .bold))
                    .monospacedDigit()
                    .opacity(0.8)
            }
            .foregroundStyle(active ? .white : palette.snippet)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(active ? palette.accent : palette.elevatedBackground, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func triageCard(entry: RSSEntry) -> some View {
        let pred = store.triageScores[entry.id]
        let bucket = pred?.bucket ?? .skim
        let yt = entry.youtubeVideoID.flatMap { store.youtubeSummaries[$0] }
        let cluster = store.cluster(forPrimaryID: entry.id)

        return VStack(alignment: .leading, spacing: 12) {
            // Top source + bucket row
            HStack(spacing: 8) {
                FeedFaviconView(feedId: entry.feedId, fallbackTitle: entry.sourceTitle, size: 18)
                Text(entry.sourceTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.snippet)
                    .lineLimit(1)
                Text("· \(entry.relativeAgeString())")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(palette.metadata)
                Spacer()
                Text(bucket.shortLabel)
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(bucketColor(bucket))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(bucketColor(bucket).opacity(0.14), in: Capsule())
            }

            if let hero = store.heroImageURL(for: entry) {
                ZStack(alignment: .bottomTrailing) {
                    CachedAsyncImage(url: hero, contentMode: .fill, cornerRadius: 10)
                        .frame(height: metrics.formFactor == .duoUnfolded ? 240 : 175)
                        .frame(maxWidth: .infinity)
                        .clipped()
                    if let dur = yt?.durationLabel {
                        Text(dur)
                            .font(.system(size: 11, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .padding(8)
                    }
                }
            }

            Text(HeadlineBalancer.balanceForEditorialDisplay(entry.title))
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(palette.titleUnread)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(entry.title)

            if let cluster {
                Text("\(cluster.memberIds.count) sources" + (cluster.divergenceNote.isEmpty ? "" : " · Differs: \(cluster.divergenceNote)"))
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(palette.accent)
                    .lineLimit(2)
            }

            Text(yt?.summary ?? entry.snippet)
                .font(.system(size: 14.5))
                .foregroundStyle(palette.snippet)
                .lineLimit(4)

            Spacer(minLength: 4)

            // 1-line why explanation + 1-tap correction pills
            VStack(alignment: .leading, spacing: 8) {
                Text(pred?.reason ?? "Ranked by freshness and feed history")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.metadata)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text("Retrain:")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.metadata)
                    ForEach(TriageBucket.allCases) { target in
                        Button {
                            store.overrideTriage(entryId: entry.id, bucket: target)
                        } label: {
                            Text(target.label)
                                .font(.system(size: 11, weight: bucket == target ? .bold : .medium))
                                .foregroundStyle(bucket == target ? .white : palette.snippet)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(bucket == target ? bucketColor(target) : palette.elevatedBackground, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(ClassicLayout.cardInset(isCompact: false))
        .frame(maxWidth: 520, maxHeight: metrics.formFactor == .duoUnfolded ? 560 : .infinity, alignment: .top)
        .background(palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 1)
        }
        .shadow(color: .black.opacity(palette.isDark ? 0.30 : 0.08), radius: 10, y: 4)
    }

    fileprivate enum DeckAction: Equatable { case skip, read, save }

    private func undo() {
        if let cardUndoID, cardUndoID == store.undoBanner?.id { processedCount = max(0, processedCount - 1) }
        store.performUndo()
    }

    private func performAction(_ action: DeckAction, on entry: RSSEntry) {
        if metrics.usesTabletopSplit {
            commitAction(action, on: entry)
        } else {
            guard !isProcessing else { return }
            programDismissAction = action
        }
    }

    private func commitAction(_ action: DeckAction, on entry: RSSEntry) {
        guard !isProcessing else { return }
        isProcessing = true
        Haptics.actionThreshold()
        defer {
            isProcessing = false
            programDismissAction = nil
        }
        guard store.allCachedEntriesByID[entry.id]?.isUnread == true else { return }
        processedCount += 1
        switch action {
        case .save:
            if !entry.starred { store.toggleBookmark(for: entry.id) }
            store.setEntriesStatus([entry.id], status: .read, showUndo: false)
        case .skip:
            store.recordBehavior(entryId: entry.id, eventType: .triageSkip)
            store.setEntriesStatus([entry.id], status: .read, showUndo: true, label: "Skipped story")
        case .read:
            store.recordBehavior(entryId: entry.id, eventType: .triageSkim)
            store.setEntriesStatus([entry.id], status: .read, showUndo: true, label: "Marked read")
        }
        if action != .save { cardUndoID = store.undoBanner?.id }
    }

    private func bottomActionBar(for entry: RSSEntry, queue: [RSSEntry]) -> some View {
        ClassicGlassGroup(spacing: 10) {
            HStack(spacing: 14) {
                Button {
                    performAction(.skip, on: entry)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "xmark")
                            .font(.system(size: 18, weight: .bold))
                            .frame(width: 48, height: 48)
                            .background(palette.elevatedBackground, in: Circle())
                        Text("Skip")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.snippet)
                }
                .buttonStyle(.plain)

                Button {
                    performAction(.read, on: entry)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 18, weight: .bold))
                            .frame(width: 48, height: 48)
                            .background(palette.accentSoft, in: Circle())
                        Text("Read")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.accent)
                }
                .buttonStyle(.plain)

                Button {
                    performAction(.save, on: entry)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 18, weight: .bold))
                            .frame(width: 48, height: 48)
                            .background(palette.accent, in: Circle())
                            .foregroundStyle(.white)
                        Text("Save")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    store.openArticle(entry, within: queue)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 48, height: 48)
                            .background(palette.elevatedBackground, in: Circle())
                        Text("Open")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.titleUnread)
                }
                .buttonStyle(.plain)

                if store.undoBanner != nil {
                    Button {
                        undo()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 16, weight: .bold))
                                .frame(width: 44, height: 44)
                                .background(palette.elevatedBackground, in: Circle())
                            Text("Undo")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(palette.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .classicGlassChrome(in: Capsule(), interactive: true)
            .shadow(color: .black.opacity(palette.isDark ? 0.32 : 0.10), radius: 12, y: 4)
        }
        .padding(.bottom, 14)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 54))
                .foregroundStyle(palette.accent)
            Text("Inbox Triaged")
                .font(.title2.bold())
                .foregroundStyle(palette.titleUnread)
            Text(processedCount > 0 ? "You cleared \(processedCount) stories." : "No unread stories in this bucket.")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(palette.metadata)
            if selectedBucket != nil {
                Button("View All Unread") { selectedBucket = nil }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
            }
            Spacer()
        }
    }

    private func bucketColor(_ bucket: TriageBucket) -> Color {
        switch bucket {
        case .mustRead: palette.accent
        case .skim: Color(hex: 0xC98A1C)
        case .skip: palette.metadata
        }
    }
}

/// Isolates high-frequency triage card drag state so 120Hz horizontal/vertical gestures
/// never re-sort or re-evaluate the triage queue, bucket bar, or cards underneath.
private struct DraggableTriageCard<Content: View>: View {
    let threshold: CGFloat
    let accentColor: Color
    let containerSize: CGSize
    @Binding var triggeredAction: TriageDeckView.DeckAction?
    let content: Content
    let onCommit: (TriageDeckView.DeckAction) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGSize = .zero
    @State private var isDismissing = false
    @State private var dismissTask: Task<Void, Never>? = nil

    var body: some View {
        content
            .compositingGroup()
            .overlay(alignment: .center) {
                dragStamp
            }
            .offset(dragOffset)
            .rotationEffect(reduceMotion ? .zero : .degrees(Double(dragOffset.width / 22)))
            .gesture(cardDragGesture)
            .onChange(of: triggeredAction) { _, action in
                guard let action, !isDismissing else { return }
                flyOut(action, velocity: 0)
            }
            .onDisappear {
                dismissTask?.cancel()
                dismissTask = nil
            }
    }

    @ViewBuilder
    private var dragStamp: some View {
        if dragOffset.width > 42 {
            stampPill(text: "SAVE", color: accentColor, icon: "bookmark.fill")
        } else if dragOffset.width < -42 {
            stampPill(text: "SKIP", color: Color(hex: 0x6E767E), icon: "xmark")
        } else if dragOffset.height < -48 {
            stampPill(text: "READ", color: accentColor, icon: "checkmark")
        }
    }

    private func stampPill(text: String, color: Color, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.system(size: 20, weight: .black))
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(color.opacity(0.92), in: Capsule())
    }

    private var cardDragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard !isDismissing else { return }
                dragOffset = value.translation
            }
            .onEnded { value in
                guard !isDismissing else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                let vx = value.velocity.width
                let vy = value.velocity.height
                if dx > threshold || vx > 750 {
                    flyOut(.save, velocity: abs(vx))
                } else if dx < -threshold || vx < -750 {
                    flyOut(.skip, velocity: abs(vx))
                } else if dy < -105 || vy < -750 {
                    flyOut(.read, velocity: abs(vy))
                } else {
                    withAnimation(ClassicMotion.feedback(reduceMotion: reduceMotion)) {
                        dragOffset = .zero
                    }
                }
            }
    }

    private func flyOut(_ action: TriageDeckView.DeckAction, velocity: CGFloat) {
        isDismissing = true
        let exitX = max(containerSize.width + 80, 460)
        let exitY = max(containerSize.height + 80, 560)
        let target: CGSize = switch action {
        case .save: CGSize(width: exitX, height: 0)
        case .skip: CGSize(width: -exitX, height: 0)
        case .read: CGSize(width: 0, height: -exitY)
        }
        let duration: Double = reduceMotion ? 0.08 : (velocity > 900 ? 0.13 : 0.17)
        withAnimation(.easeOut(duration: duration)) {
            dragOffset = target
        }
        dismissTask?.cancel()
        dismissTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(duration * 1000)))
            guard !Task.isCancelled else { return }
            onCommit(action)
        }
    }
}
