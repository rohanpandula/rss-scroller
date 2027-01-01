import RSSScrollerCore
import SwiftUI

/// Presents "Copy All Text & Links" (AI summary, all tweets, GitHub repos, links)
/// as the primary action before opening the native system share menu.
struct SharePostSheet: View {
    let entry: RSSEntry
    var youtubeSummary: YouTubeSummary? = nil
    let onCopied: (String) -> Void

    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    private var payload: PostCopyPayload {
        PostCopyFormatter.buildPayload(entry: entry, youtubeSummary: youtubeSummary)
    }

    private var copySubtitle: String {
        if entry.isXCluster {
            return "Summary, tweets, repos & links"
        }
        if entry.isXPost {
            return "Tweet, quotes, repos & links"
        }
        return "Full post text & all links"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Share Post")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(palette.titleUnread)
                    Text(entry.title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(palette.snippet)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(palette.metadata.opacity(0.75))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }

            HStack(spacing: 6) {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 10.5, weight: .semibold))
                Text(payload.summaryBadge)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(palette.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(palette.accentSoft, in: Capsule())

            Button {
                PairingClipboard.copy(payload.text)
                Haptics.actionThreshold()
                let msg = entry.isXCluster
                    ? "Copied summary, tweets & links"
                    : "Copied all text & links"
                dismiss()
                onCopied(msg)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "doc.on.doc.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Copy All Text & Links")
                            .font(.system(size: 15, weight: .bold))
                        Text(copySubtitle)
                            .font(.system(size: 11.5, weight: .medium))
                            .opacity(0.88)
                            .lineLimit(2)
                    }
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(palette.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(EditorialPrimaryCTAButtonStyle(cornerRadius: 12))

            VStack(spacing: 8) {
                ShareLink(item: payload.text, subject: Text(entry.title)) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14.5, weight: .semibold))
                            .frame(width: 22)
                        Text("Share Full Text…")
                            .font(.system(size: 14.5, weight: .semibold))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.metadata)
                    }
                    .foregroundStyle(palette.titleUnread)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.75)
                    }
                }
                .buttonStyle(.plain)

                if let url = URL(string: entry.url) {
                    ShareLink(item: url, subject: Text(entry.title)) {
                        HStack(spacing: 10) {
                            Image(systemName: "link")
                                .font(.system(size: 14.5, weight: .semibold))
                                .frame(width: 22)
                            Text("Share Link Only…")
                                .font(.system(size: 14.5, weight: .semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.metadata)
                        }
                        .foregroundStyle(palette.titleUnread)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.75)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        #if os(iOS)
        .presentationDetents([.height(340), .medium])
        .presentationDragIndicator(.visible)
        #else
        .frame(width: 390, height: 340)
        #endif
    }
}
