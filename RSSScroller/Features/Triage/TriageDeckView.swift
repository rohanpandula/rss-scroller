import RSSScrollerCore
import SwiftUI

struct TriageDeckView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics
    @Environment(\.dismiss) private var dismiss

    @State private var selectedBucket: TriageBucket? = nil
    @State private var dragOffset: CGSize = .zero
    @State private var processedCount: Int = 0
    @State private var isProcessing = false
    @State private var cardUndoID: UUID?
    @State private var initialTotal: Int = 0

    private var queue: [RSSEntry] { store.triageQueue(bucket: selectedBucket) }
    private var skipCount: Int { store.triageQueue(bucket: .skip).count }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                bucketBar

                Divider().overlay(palette.hairline)

                if queue.isEmpty {
                    emptyState
                    if store.undoBanner != nil {
                        Button("Undo", action: undo).padding()
                    }
                } else if metrics.usesTabletopSplit, let top = queue.first {
                    VStack(spacing: 0) {
                        triageCard(entry: top, isTop: true)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        ZStack {
                            palette.drawerBackground
                            Rectangle().fill(palette.hairline).frame(height: 0.5)
                        }
                        .frame(height: CGFloat(max(20.0, metrics.hingeGutterWidth)))
                        bottomActionBar(for: top)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(palette.drawerBackground)
                    }
                } else {
                    ZStack {
                        palette.background

                        // Render top 3 cards stacked
                        ForEach(Array(queue.prefix(3).enumerated()).reversed(), id: \.element.id) { idx, entry in
                            let isTop = idx == 0
                            triageCard(entry: entry, isTop: isTop)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 14)
                                .scaleEffect(1.0 - CGFloat(idx) * 0.035)
                                .offset(y: CGFloat(idx) * 10)
                                .offset(isTop ? dragOffset : .zero)
                                .rotationEffect(isTop ? .degrees(Double(dragOffset.width / 22)) : .zero)
                                .opacity(isTop ? 1.0 : (idx == 1 ? 0.92 : 0.8))
                                .gesture(isTop ? cardDragGesture(for: entry) : nil)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    if let top = queue.first {
                        bottomActionBar(for: top)
                    }
                }
            }
            .disabled(isProcessing)
            .background(palette.background)
            .navigationTitle("Triage")
            .inlineNavigationBarTitle()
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
                        .foregroundStyle(palette.accent)
                    }
                }
            }
            .onAppear {
                initialTotal = max(1, queue.count)
            }
        }
    }

    private var bucketBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                bucketPill(label: "All", count: store.triageQueue(bucket: nil).count, active: selectedBucket == nil) {
                    selectedBucket = nil
                }
                ForEach(TriageBucket.allCases) { bucket in
                    bucketPill(
                        label: bucket.label,
                        count: store.triageQueue(bucket: bucket).count,
                        active: selectedBucket == bucket
                    ) {
                        selectedBucket = bucket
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
        Button(action: action) {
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

    private func triageCard(entry: RSSEntry, isTop: Bool) -> some View {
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
                            .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 5))
                            .padding(8)
                    }
                }
            }

            Text(entry.title)
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(palette.titleUnread)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            if let cluster {
                Text("\(cluster.memberIds.count) sources" + (cluster.divergenceNote.isEmpty ? "" : " · Differs: \(cluster.divergenceNote)"))
                    .font(.system(size: 12, weight: .medium))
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
            .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(18)
        .frame(maxWidth: 520, maxHeight: metrics.formFactor == .duoUnfolded ? 560 : .infinity, alignment: .top)
        .background(palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 1)
        }
        .overlay(alignment: .center) {
            if isTop { dragStamp }
        }
        .shadow(color: .black.opacity(palette.isDark ? 0.35 : 0.09), radius: 14, y: 6)
    }

    @ViewBuilder
    private var dragStamp: some View {
        if dragOffset.width > 42 {
            stampPill(text: "SAVE", color: palette.accent, icon: "bookmark.fill")
        } else if dragOffset.width < -42 {
            stampPill(text: "SKIP", color: Color(hex: 0x6E767E), icon: "xmark")
        } else if dragOffset.height < -48 {
            stampPill(text: "READ", color: palette.accent, icon: "checkmark")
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
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    private func cardDragGesture(for entry: RSSEntry) -> some Gesture {
        let threshold = CGFloat(metrics.horizontalCardSwipeThreshold)
        return DragGesture(minimumDistance: 10)
            .onChanged { value in
                dragOffset = value.translation
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if dx > threshold {
                    performAction(.save, on: entry)
                } else if dx < -threshold {
                    performAction(.skip, on: entry)
                } else if dy < -110 {
                    performAction(.read, on: entry)
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        dragOffset = .zero
                    }
                }
            }
    }

    private enum DeckAction { case skip, read, save }

    private func undo() {
        if let cardUndoID, cardUndoID == store.undoBanner?.id { processedCount = max(0, processedCount - 1) }
        store.performUndo()
    }

    private func performAction(_ action: DeckAction, on entry: RSSEntry) {
        guard !isProcessing else { return }
        isProcessing = true
        let targetOffset: CGSize = switch action {
        case .save: CGSize(width: 480, height: 0)
        case .skip: CGSize(width: -480, height: 0)
        case .read: CGSize(width: 0, height: -620)
        }
        Haptics.actionThreshold()
        withAnimation(.easeOut(duration: 0.18)) {
            dragOffset = targetOffset
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
            isProcessing = false
            dragOffset = .zero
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
    }

    private func bottomActionBar(for entry: RSSEntry) -> some View {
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
