import SwiftUI
#if os(iOS)
import SafariServices
import UIKit

struct SafariView: UIViewControllerRepresentable {
    let url: URL
    var entersReaderIfAvailable: Bool = false
    var accentColor: Color = Color(hex: 0x2BB24C)

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.entersReaderIfAvailable = entersReaderIfAvailable
        config.barCollapsingEnabled = true
        let vc = SFSafariViewController(url: url, configuration: config)
        vc.preferredControlTintColor = UIColor(accentColor)
        return vc
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
#else
import WebKit

private struct MacWebView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.load(URLRequest(url: url))
        return web
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if nsView.url != url {
            nsView.load(URLRequest(url: url))
        }
    }
}

struct SafariView: View {
    let url: URL
    var entersReaderIfAvailable: Bool = false
    var accentColor: Color = Color(hex: 0x2BB24C)

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(url.host(percentEncoded: false) ?? url.absoluteString)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button("Open in Browser") {
                    PlatformBrowser.open(url)
                }
                .buttonStyle(.bordered)
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
            }
            .padding(12)
            Divider()
            MacWebView(url: url)
        }
        .frame(minWidth: 780, minHeight: 580)
    }
}
#endif

struct ImageLightboxView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            CachedAsyncImage(url: url, contentMode: .fit, cornerRadius: 0)
                .scaleEffect(scale)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scale = max(1.0, min(4.0, lastScale * value))
                        }
                        .onEnded { _ in
                            lastScale = scale
                            if scale < 1.05 {
                                withAnimation(.spring(response: 0.25)) {
                                    scale = 1.0
                                    lastScale = 1.0
                                }
                            }
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.25)) {
                        if scale > 1.2 {
                            scale = 1.0
                            lastScale = 1.0
                        } else {
                            scale = 2.2
                            lastScale = 2.2
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white.opacity(0.9), .black.opacity(0.5))
                    .padding(18)
            }
            .accessibilityLabel("Close image")
        }
    }
}
