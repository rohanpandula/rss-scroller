import RSSScrollerCore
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var scale: CGFloat = 1.0
    @State private var baseScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var dismissDragY: CGFloat = 0
    @State private var naturalImageSize: CGSize? = nil
    @GestureState private var isDragActive = false

    private var isTransformed: Bool {
        scale > 1.05 || abs(offset.width) > 1 || abs(offset.height) > 1
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Color.black
                    .opacity(Double(max(0.45, 1.0 - abs(dismissDragY) / 360.0)))
                    .ignoresSafeArea()

                CachedAsyncImage(
                    url: url,
                    contentMode: .fit,
                    cornerRadius: 0,
                    onImageSize: { naturalImageSize = $0 }
                )
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(scale)
                .offset(x: offset.width, y: offset.height + dismissDragY)
                .contentShape(Rectangle())
                .gesture(
                    MagnifyGesture()
                        .onChanged { value in
                            if dismissDragY != 0 { dismissDragY = 0 }
                            let nextScale = CGFloat(
                                PhotoInspectorMath.clampedScale(Double(baseScale * value.magnification))
                            )
                            scale = nextScale
                            let clamped = PhotoInspectorMath.clampedOffset(
                                x: Double(offset.width),
                                y: Double(offset.height),
                                containerWidth: Double(geo.size.width),
                                containerHeight: Double(geo.size.height),
                                scale: Double(nextScale),
                                imageWidth: naturalImageSize.map { Double($0.width) },
                                imageHeight: naturalImageSize.map { Double($0.height) }
                            )
                            offset = CGSize(width: clamped.x, height: clamped.y)
                        }
                        .onEnded { _ in
                            dismissDragY = 0
                            if scale < 1.05 {
                                resetTransform()
                            } else {
                                baseScale = scale
                                baseOffset = offset
                            }
                        }
                        .simultaneously(with:
                            DragGesture(minimumDistance: 2)
                                .updating($isDragActive) { _, state, _ in
                                    state = true
                                }
                                .onChanged { value in
                                    if scale > 1.01 {
                                        if dismissDragY != 0 { dismissDragY = 0 }
                                        let clamped = PhotoInspectorMath.clampedOffset(
                                            x: Double(baseOffset.width + value.translation.width),
                                            y: Double(baseOffset.height + value.translation.height),
                                            containerWidth: Double(geo.size.width),
                                            containerHeight: Double(geo.size.height),
                                            scale: Double(scale),
                                            imageWidth: naturalImageSize.map { Double($0.width) },
                                            imageHeight: naturalImageSize.map { Double($0.height) }
                                        )
                                        offset = CGSize(width: clamped.x, height: clamped.y)
                                    } else {
                                        dismissDragY = value.translation.height
                                    }
                                }
                                .onEnded { value in
                                    if scale > 1.01 {
                                        dismissDragY = 0
                                        baseOffset = offset
                                    } else if abs(value.translation.height) > 110 {
                                        dismiss()
                                    } else {
                                        withAnimation(ClassicMotion.feedback(reduceMotion: reduceMotion)) {
                                            dismissDragY = 0
                                        }
                                    }
                                }
                        )
                )
                .onChange(of: isDragActive) { _, active in
                    guard !active else { return }
                    if scale > 1.01 {
                        dismissDragY = 0
                        baseOffset = offset
                    } else if dismissDragY != 0 {
                        withAnimation(ClassicMotion.feedback(reduceMotion: reduceMotion)) {
                            dismissDragY = 0
                        }
                    }
                }
                .onChange(of: geo.size) { _, newSize in
                    reclampOffset(containerSize: newSize)
                }
                .onChange(of: naturalImageSize) { _, _ in
                    reclampOffset(containerSize: geo.size)
                }
                .onTapGesture(count: 2) {
                    withAnimation(ClassicMotion.inspect(reduceMotion: reduceMotion)) {
                        dismissDragY = 0
                        if scale > 1.2 {
                            scale = 1.0
                            baseScale = 1.0
                            offset = .zero
                            baseOffset = .zero
                        } else {
                            scale = 2.2
                            baseScale = 2.2
                            offset = .zero
                            baseOffset = .zero
                        }
                    }
                }

                HStack(spacing: 12) {
                    if isTransformed {
                        Button {
                            resetTransform()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("Reset")
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(.black.opacity(0.55), in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.75))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Reset zoom")
                        .transition(ClassicMotion.toastTransition(reduceMotion: reduceMotion))
                    }

                    Spacer()

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(.white.opacity(0.9), .black.opacity(0.5))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close image")
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .animation(
                    isTransformed
                        ? ClassicMotion.enter(reduceMotion: reduceMotion)
                        : ClassicMotion.exit(reduceMotion: reduceMotion),
                    value: isTransformed
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func reclampOffset(containerSize: CGSize) {
        if scale <= 1.01 {
            offset = .zero
            baseOffset = .zero
            return
        }
        let clampedOffset = PhotoInspectorMath.clampedOffset(
            x: Double(offset.width),
            y: Double(offset.height),
            containerWidth: Double(containerSize.width),
            containerHeight: Double(containerSize.height),
            scale: Double(scale),
            imageWidth: naturalImageSize.map { Double($0.width) },
            imageHeight: naturalImageSize.map { Double($0.height) }
        )
        let clampedBase = PhotoInspectorMath.clampedOffset(
            x: Double(baseOffset.width),
            y: Double(baseOffset.height),
            containerWidth: Double(containerSize.width),
            containerHeight: Double(containerSize.height),
            scale: Double(scale),
            imageWidth: naturalImageSize.map { Double($0.width) },
            imageHeight: naturalImageSize.map { Double($0.height) }
        )
        offset = CGSize(width: clampedOffset.x, height: clampedOffset.y)
        baseOffset = CGSize(width: clampedBase.x, height: clampedBase.y)
    }

    private func resetTransform() {
        withAnimation(ClassicMotion.inspect(reduceMotion: reduceMotion)) {
            scale = 1.0
            baseScale = 1.0
            offset = .zero
            baseOffset = .zero
            dismissDragY = 0
        }
    }
}
