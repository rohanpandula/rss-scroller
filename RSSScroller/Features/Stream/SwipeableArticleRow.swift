import RSSScrollerCore
import SwiftUI

struct SwipeableArticleRow<Content: View>: View {
    let entry: RSSEntry
    let onTap: () -> Void
    let onMarkPageRead: () -> Void
    let onMarkAboveRead: () -> Void
    let onFetchFullText: () -> Void
    let onOpenBrowser: () -> Void
    let content: Content

    init(
        entry: RSSEntry,
        onTap: @escaping () -> Void,
        onMarkPageRead: @escaping () -> Void,
        onMarkAboveRead: @escaping () -> Void,
        onFetchFullText: @escaping () -> Void,
        onOpenBrowser: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.entry = entry
        self.onTap = onTap
        self.onMarkPageRead = onMarkPageRead
        self.onMarkAboveRead = onMarkAboveRead
        self.onFetchFullText = onFetchFullText
        self.onOpenBrowser = onOpenBrowser
        self.content = content()
    }

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette

    @State private var offsetX: CGFloat = 0
    @State private var lockedAxis: Axis?
    @State private var dragLockBaselineX: CGFloat = 0
    @State private var triggeredHapticStage: Int = 0

    private let shortLeftThreshold: CGFloat = -64
    private let longLeftThreshold: CGFloat = -148
    private let rightThreshold: CGFloat = 64

    var body: some View {
        ZStack {
            if abs(offsetX) > 2 {
                actionBackdrop
            }

            content
                .background(palette.cardBackground)
                .offset(x: offsetX)
                .contentShape(Rectangle())
                .onTapGesture {
                    if abs(offsetX) < 4 {
                        onTap()
                    } else {
                        withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 360, damping: 32)) { offsetX = 0 }
                    }
                }
                .simultaneousGesture(horizontalSwipeGesture)
        }
        .clipped()
        .contextMenu {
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
            Button {
                onMarkAboveRead()
            } label: {
                Label("Mark Above as Read", systemImage: "checkmark.rectangle.stack")
            }
            Divider()
            Button {
                store.deepDiveEntry = entry
            } label: {
                Label("Dig Deeper into \(entry.sourceTitle)", systemImage: "arrow.right.circle")
            }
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
            Divider()
            if !entry.isYouTubeVideo && !entry.isXPost && DiscussionDetector.detect(entry: entry) == nil {
                Button {
                    onFetchFullText()
                } label: {
                    Label("Fetch Full Article", systemImage: "doc.text.magnifyingglass")
                }
            }
            Button {
                onOpenBrowser()
            } label: {
                Label("Open Website", systemImage: "safari")
            }
            if let url = URL(string: entry.url) {
                ShareLink(item: url, subject: Text(entry.title)) {
                    Label("Share Link", systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    @ViewBuilder
    private var actionBackdrop: some View {
        if offsetX < -4 {
            let isLong = offsetX <= longLeftThreshold
            let action = isLong ? store.preferences.swipeLeftLong : store.preferences.swipeLeftShort
            if action != .none {
                let armed = isLong || offsetX <= shortLeftThreshold
                HStack {
                    Spacer()
                    HStack(spacing: 6) {
                        if armed {
                            Text(backdropLabel(for: action))
                                .font(.system(size: 12, weight: .bold))
                        }
                        Image(systemName: backdropIcon(for: action))
                            .font(.system(size: isLong ? 19 : 17, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.trailing, 20)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(armed ? palette.accent.opacity(isLong ? 1.0 : 0.88) : palette.metadata.opacity(0.55))
            }
        } else if offsetX > 4 {
            let action = store.preferences.swipeRight
            if action != .none {
                let armed = offsetX >= rightThreshold
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: backdropIcon(for: action))
                            .font(.system(size: 17, weight: .bold))
                        if armed {
                            Text(backdropLabel(for: action))
                                .font(.system(size: 12, weight: .bold))
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.leading, 20)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(armed ? palette.accent : palette.metadata.opacity(0.55))
            }
        }
    }

    private func backdropLabel(for action: SwipeActionType) -> String {
        switch action {
        case .toggleRead: entry.isUnread ? "Read" : "Unread"
        case .markPageRead: "Page Read"
        case .toggleSaveForLater: entry.starred ? "Unsave" : "Save"
        case .none: ""
        }
    }

    private func backdropIcon(for action: SwipeActionType) -> String {
        switch action {
        case .toggleRead: entry.isUnread ? "checkmark" : "arrow.uturn.backward"
        case .markPageRead: "checkmark.circle.fill"
        case .toggleSaveForLater: entry.starred ? "bookmark.slash.fill" : "bookmark.fill"
        case .none: ""
        }
    }

    private func perform(_ action: SwipeActionType) {
        switch action {
        case .toggleRead: store.toggleReadStatus(for: entry.id)
        case .toggleSaveForLater: store.toggleBookmark(for: entry.id)
        case .markPageRead: onMarkPageRead()
        case .none: break
        }
    }

    private var horizontalSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if lockedAxis == nil {
                    if abs(dx) > abs(dy) * 1.25 {
                        lockedAxis = .horizontal
                        dragLockBaselineX = dx
                    } else if abs(dy) > abs(dx) * 1.15 {
                        lockedAxis = .vertical
                    }
                }
                guard lockedAxis == .horizontal else { return }
                let adjusted = dx - dragLockBaselineX
                let clamped = max(-220, min(140, adjusted))
                offsetX = clamped

                let stage: Int
                if clamped <= longLeftThreshold {
                    stage = -2
                } else if clamped <= shortLeftThreshold {
                    stage = -1
                } else if clamped >= rightThreshold {
                    stage = 1
                } else {
                    stage = 0
                }
                if stage != triggeredHapticStage && stage != 0 {
                    Haptics.actionThreshold()
                }
                triggeredHapticStage = stage
            }
            .onEnded { value in
                let wasHorizontal = lockedAxis == .horizontal
                let baseline = dragLockBaselineX
                defer {
                    lockedAxis = nil
                    dragLockBaselineX = 0
                    triggeredHapticStage = 0
                }
                guard wasHorizontal else { return }
                let finalX = value.translation.width - baseline
                if finalX <= longLeftThreshold {
                    perform(store.preferences.swipeLeftLong)
                } else if finalX <= shortLeftThreshold {
                    perform(store.preferences.swipeLeftShort)
                } else if finalX >= rightThreshold {
                    perform(store.preferences.swipeRight)
                }
                let remaining = max(40, abs(offsetX))
                let initialVelocity = min(8.0, abs(value.velocity.width) / remaining)
                withAnimation(.interpolatingSpring(mass: 1.0, stiffness: 360, damping: 32, initialVelocity: initialVelocity)) {
                    offsetX = 0
                }
            }
    }
}
