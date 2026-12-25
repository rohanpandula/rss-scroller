import FeedlyClassicCore
import SwiftUI
import WebKit

#if canImport(UIKit)
struct YouTubeEmbedView: UIViewRepresentable {
    let videoID: String

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: .zero, configuration: config)
        web.scrollView.isScrollEnabled = false
        web.isOpaque = false
        web.backgroundColor = .black
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        guard let url = URL(string: "https://www.youtube-nocookie.com/embed/\(videoID)?playsinline=1&rel=0") else { return }
        if uiView.url?.absoluteString != url.absoluteString {
            uiView.load(URLRequest(url: url))
        }
    }
}
#else
struct YouTubeEmbedView: NSViewRepresentable {
    let videoID: String

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let web = WKWebView(frame: .zero, configuration: config)
        return web
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        guard let url = URL(string: "https://www.youtube-nocookie.com/embed/\(videoID)?playsinline=1&rel=0") else { return }
        if nsView.url?.absoluteString != url.absoluteString {
            nsView.load(URLRequest(url: url))
        }
    }
}
#endif

struct YouTubeReaderView: View {
    let entry: RSSEntry
    let videoID: String
    let onOpenAsk: () -> Void

    @Environment(FeedlyStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @State private var detail: YouTubeSummary?
    @State private var isLoading = false
    @State private var showTranscript = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                YouTubeEmbedView(videoID: videoID)
                    .frame(height: 248)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .background(Color.black, in: RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        FeedFaviconView(feedId: entry.feedId, fallbackTitle: entry.sourceTitle, size: 17)
                        Text(entry.sourceTitle.uppercased())
                            .font(.system(size: 11.5, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(palette.accent)
                        if let dur = detail?.durationLabel ?? store.youtubeSummaries[videoID]?.durationLabel {
                            Text("· \(dur)")
                                .font(.system(size: 12, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(palette.metadata)
                        }
                        Spacer()
                        Text(entry.relativeAgeString())
                            .font(.system(size: 12))
                            .foregroundStyle(palette.metadata)
                    }
                    Text(entry.title)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(palette.titleUnread)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("SUMMARY")
                            .font(.system(size: 10.5, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(palette.accent)
                        Spacer()
                        if isLoading { ProgressView().scaleEffect(0.75) }
                    }
                    Text(summaryText)
                        .font(.system(size: 15))
                        .lineSpacing(4.5)
                        .foregroundStyle(palette.titleUnread.opacity(0.92))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 12))

                HStack(spacing: 10) {
                    Button(action: onOpenAsk) {
                        Label("Ask the Video", systemImage: "text.magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.accent, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)

                    Button {
                        if let ytURL = URL(string: "https://www.youtube.com/watch?v=\(videoID)") {
                            PlatformBrowser.open(ytURL)
                        }
                    } label: {
                        Label("YouTube", systemImage: "arrow.up.right.square")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.titleUnread)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .overlay {
                                RoundedRectangle(cornerRadius: 10).stroke(palette.hairline, lineWidth: 1)
                            }
                    }
                    .buttonStyle(.plain)
                }

                if let segments = detail?.transcriptSegments, !segments.isEmpty {
                    DisclosureGroup("Transcript (\(segments.count) lines)", isExpanded: $showTranscript) {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(segments.prefix(200)) { seg in
                                HStack(alignment: .top, spacing: 10) {
                                    Text(seg.timestampString)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(palette.accent)
                                        .frame(width: 44, alignment: .leading)
                                    Text(seg.text)
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(palette.snippet)
                                }
                            }
                        }
                        .padding(.top, 8)
                    }
                    .tint(palette.accent)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 56)
            .padding(.bottom, 86)
            .frame(maxWidth: .infinity)
        }
        .background(palette.background)
        .task(id: videoID) {
            isLoading = true
            detail = await store.loadYouTubeDetail(entry: entry)
            isLoading = false
        }
    }

    private var summaryText: String {
        if let s = detail?.summary, !s.isEmpty { return s }
        if let s = store.youtubeSummaries[videoID]?.summary, !s.isEmpty { return s }
        return isLoading ? "Fetching transcript and generating summary…" : (entry.snippet.isEmpty ? "Tap Ask the Video or Open in YouTube." : entry.snippet)
    }
}
