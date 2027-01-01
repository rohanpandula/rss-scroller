import RSSScrollerCore
import SwiftUI

struct AllDoneEmptyView: View {
    let destination: StreamDestination
    let onNextUnread: (StreamDestination) -> Void
    let onShowRead: () -> Void
    let onRefresh: () -> Void

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette

    var body: some View {
        VStack(spacing: 18) {
            Spacer()

            ZStack {
                Circle()
                    .fill(palette.accentSoft)
                    .frame(width: 82, height: 82)
                Image(systemName: destination == .readLater ? "bookmark" : "checkmark")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(palette.accent)
            }
            .editorialStagger(index: 0)

            VStack(spacing: 6) {
                Text(destination == .readLater ? "No Saved Stories" : "All Done!")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(palette.titleUnread)
                Text(subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(palette.snippet)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }
            .editorialStagger(index: 1)

            VStack(spacing: 10) {
                if destination != .readLater, let next = store.nextUnreadDestination() {
                    Button {
                        onNextUnread(next)
                    } label: {
                        HStack(spacing: 8) {
                            Text("Next: \(next.title)")
                                .font(.system(size: 15, weight: .semibold))
                            Image(systemName: "arrow.right")
                                .font(.system(size: 13, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .background(palette.accent, in: Capsule())
                    }
                    .buttonStyle(EditorialPrimaryCTAButtonStyle(isCapsule: true))
                }

                HStack(spacing: 14) {
                    if destination != .readLater && store.preferences.unreadOnly {
                        Button("Show Read Stories", action: onShowRead)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.accent)
                            .buttonStyle(.plain)
                    }
                    Button("Refresh", action: onRefresh)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.metadata)
                        .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
            .editorialStagger(index: 2)

            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.background)
    }

    private var subtitle: String {
        switch destination {
        case .readLater:
            "Swipe right on any headline or tap the bookmark ribbon to save it here."
        case .today:
            "You've read everything from the last 36 hours."
        default:
            "No unread stories left in \(destination.title)."
        }
    }
}
