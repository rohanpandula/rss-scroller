import RSSScrollerCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

private struct DuoLayoutMetricsKey: EnvironmentKey {
    static let defaultValue = DuoLayoutMetrics.derive(
        width: 393,
        height: 852,
        isCompactWidth: true,
        isCompactHeight: false,
        isPadIdiom: false
    )
}

private struct HasSystemVerticalBarKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var duoLayout: DuoLayoutMetrics {
        get { self[DuoLayoutMetricsKey.self] }
        set { self[DuoLayoutMetricsKey.self] = newValue }
    }

    var hasSystemVerticalBar: Bool {
        get { self[HasSystemVerticalBarKey.self] }
        set { self[HasSystemVerticalBarKey.self] = newValue }
    }
}

#if os(iOS)
@available(iOS 27.1, *)
private struct VerticalBarEdgeReader<Content: View>: View {
    @Environment(\.toolbarVerticalEdge) private var toolbarVerticalEdge
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .environment(\.hasSystemVerticalBar, toolbarVerticalEdge != nil)
    }
}
#endif

#if canImport(UIKit)
/// Observes hardware hinge state on iPhone Duo via iOS 27.1's `UIHingeInteraction`.
/// Gracefully no-ops on iOS 18–26.x and non-foldable devices.
struct HingeObserverView: UIViewRepresentable {
    let onUpdate: @MainActor (DuoHingeStatus, Double?) -> Void

    func makeUIView(context: Context) -> HingeBridgeUIView {
        let view = HingeBridgeUIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.installObserver(onUpdate: onUpdate)
        return view
    }

    func updateUIView(_ uiView: HingeBridgeUIView, context: Context) {
        uiView.updateHandler = onUpdate
    }
}

@MainActor
final class HingeBridgeUIView: UIView {
    var updateHandler: (@MainActor (DuoHingeStatus, Double?) -> Void)?
    private var installedInteraction: AnyObject?

    func installObserver(onUpdate: @escaping @MainActor (DuoHingeStatus, Double?) -> Void) {
        self.updateHandler = onUpdate
        if #available(iOS 27.1, *) {
            let interaction = UIHingeInteraction { [weak self] _, update in
                guard let self else { return }
                guard let hinge = update.hinge else {
                    self.updateHandler?(.unknown, nil)
                    return
                }
                let mapped: DuoHingeStatus = switch hinge.status {
                case .closed: .closed
                case .partiallyOpen: .partiallyOpen
                case .fullyOpen: .fullyOpen
                case .unknown: .unknown
                @unknown default: .unknown
                }
                self.updateHandler?(mapped, Double(hinge.angle))
            }
            addInteraction(interaction)
            installedInteraction = interaction
        }
    }
}
#endif

/// Injects live, size-class + hardware-hinge-driven `DuoLayoutMetrics` across iPhone, iPhone Duo, iPad 11", and macOS.
struct DuoAdaptiveLayoutReader<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var hingeStatus: DuoHingeStatus = .unknown
    @State private var hingeAngleRadians: Double? = nil

    @ViewBuilder let content: (DuoLayoutMetrics) -> Content

    var body: some View {
        GeometryReader { proxy in
            let w = Double(proxy.size.width)
            let h = Double(proxy.size.height)
            #if canImport(UIKit)
            let isPad = UIDevice.current.userInterfaceIdiom == .pad
            let isMac = false
            let compactW = horizontalSizeClass == .compact
            let compactH = verticalSizeClass == .compact
            #else
            let isPad = false
            let isMac = true
            let compactW = w < 720
            let compactH = false
            #endif
            let metrics = DuoLayoutMetrics.derive(
                width: w,
                height: h,
                isCompactWidth: compactW,
                isCompactHeight: compactH,
                isPadIdiom: isPad,
                isMacIdiom: isMac,
                hingeStatus: hingeStatus,
                hingeAngleRadians: hingeAngleRadians
            )
            let layoutContent = content(metrics)
                .environment(\.duoLayout, metrics)
                .animation(.smooth(duration: 0.28), value: metrics.formFactor)
            #if os(iOS)
            Group {
                if #available(iOS 27.1, *) {
                    VerticalBarEdgeReader {
                        layoutContent
                    }
                } else {
                    layoutContent
                }
            }
            .background {
                HingeObserverView { status, angle in
                    if hingeStatus != status {
                        hingeStatus = status
                    }
                    if hingeAngleRadians != angle {
                        hingeAngleRadians = angle
                    }
                }
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
            }
            #else
            layoutContent
            #endif
        }
    }
}
