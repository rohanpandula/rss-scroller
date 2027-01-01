import RSSScrollerCore
import SwiftUI

enum ClassicMotion {
    static let exitDuration: Double = 0.095
    static let feedbackDuration: Double = 0.13
    static let enterDuration: Double = 0.175
    static let inspectDuration: Double = 0.24

    static func enter(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeOut(duration: 0.09)
            : .timingCurve(0.23, 1.0, 0.32, 1.0, duration: enterDuration)
    }

    static func exit(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeIn(duration: 0.08)
            : .timingCurve(0.4, 0.0, 1.0, 1.0, duration: exitDuration)
    }

    static func feedback(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeOut(duration: 0.09)
            : .spring(response: 0.22, dampingFraction: 0.82)
    }

    static func inspect(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .easeOut(duration: 0.12)
            : .spring(response: 0.30, dampingFraction: 0.86)
    }

    static func toastTransition(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 6)).combined(with: .scale(scale: 0.98)),
            removal: .opacity.combined(with: .offset(y: 4))
        )
    }

    static func bannerTransition(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .move(edge: .top)),
            removal: .opacity
        )
    }
}

struct DotMatrixLoader: View {
    var label: String? = nil
    var dotSize: CGFloat = 4.5
    var spacing: CGFloat = 3
    var tint: Color? = nil
    var axis: Axis = .vertical

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.classicPalette) private var palette

    var body: some View {
        Group {
            if axis == .horizontal {
                HStack(spacing: 10) {
                    matrix
                    labelView
                }
            } else {
                VStack(spacing: 10) {
                    matrix
                    labelView
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label ?? "Loading")
    }

    private var matrix: some View {
        TimelineView(.animation(minimumInterval: 0.08, paused: reduceMotion)) { ctx in
            let phase = reduceMotion
                ? -1.0
                : ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9
            VStack(spacing: spacing) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: spacing) {
                        ForEach(0..<3, id: \.self) { col in
                            RoundedRectangle(cornerRadius: max(1, dotSize * 0.22), style: .continuous)
                                .fill(tint ?? palette.accent)
                                .frame(width: dotSize, height: dotSize)
                                .opacity(
                                    DotMatrixMath.cellOpacity(
                                        row: row,
                                        col: col,
                                        phase: phase,
                                        reduceMotion: reduceMotion
                                    )
                                )
                        }
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var labelView: some View {
        if let label {
            Text(label)
                .font(axis == .horizontal ? .footnote : .subheadline)
                .foregroundStyle(palette.metadata)
        }
    }
}

struct EditorialMagneticSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0.5
    var milestones: [Double] = [14, 16, 18, 20, 22]
    var label: String
    var showMilestoneLabels: Bool = true

    @Environment(\.classicPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @GestureState private var isGestureActive = false
    @State private var horizontalIntentLocked: Bool? = nil
    @FocusState private var isFocused: Bool

    private let thumbRadius: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let usableWidth = max(1, geo.size.width - thumbRadius * 2)
            let progress = CGFloat(MagneticSliderMath.progress(for: value, lowerBound: range.lowerBound, upperBound: range.upperBound))
            let thumbX = thumbRadius + usableWidth * progress
            let activeDrag = isGestureActive && horizontalIntentLocked == true

            ZStack(alignment: .topLeading) {
                // Rail + fill + ticks centered at y = 14
                Capsule()
                    .fill(palette.hairline)
                    .frame(width: usableWidth, height: 4)
                    .position(x: thumbRadius + usableWidth / 2, y: 14)

                Capsule()
                    .fill(palette.accent)
                    .frame(width: max(4, usableWidth * progress), height: 4)
                    .position(x: thumbRadius + max(2, usableWidth * progress / 2), y: 14)

                ForEach(milestones, id: \.self) { milestone in
                    let mp = CGFloat(MagneticSliderMath.progress(for: milestone, lowerBound: range.lowerBound, upperBound: range.upperBound))
                    let mx = thumbRadius + usableWidth * mp
                    let isReached = value >= milestone - 0.001
                    let isCurrent = abs(value - milestone) < 0.26

                    Capsule()
                        .fill(isReached ? palette.accent : palette.metadata.opacity(0.45))
                        .frame(width: 2, height: 8)
                        .position(x: mx, y: 14)

                    if showMilestoneLabels {
                        Text("\(Int(milestone.rounded()))")
                            .font(.system(size: 9.5, weight: isCurrent ? .bold : .medium, design: .monospaced))
                            .foregroundStyle(isCurrent ? palette.titleUnread : palette.metadata)
                            .position(x: mx, y: 34)
                    }
                }

                // Drag halo
                Circle()
                    .fill(palette.accent.opacity(0.20))
                    .frame(width: 32, height: 32)
                    .scaleEffect(activeDrag ? 1.0 : 0.6)
                    .opacity(activeDrag ? 1.0 : 0.0)
                    .position(x: thumbX, y: 14)
                    .animation(ClassicMotion.feedback(reduceMotion: reduceMotion), value: activeDrag)

                // Thumb
                Circle()
                    .fill(palette.background)
                    .frame(width: 20, height: 20)
                    .overlay {
                        Circle()
                            .strokeBorder(palette.accent, lineWidth: 2)
                    }
                    .shadow(color: .black.opacity(palette.isDark ? 0.45 : 0.16), radius: 3, y: 1)
                    .scaleEffect(activeDrag && !reduceMotion ? 1.12 : 1.0)
                    .position(x: thumbX, y: 14)
                    .animation(ClassicMotion.feedback(reduceMotion: reduceMotion), value: activeDrag)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .local)
                    .updating($isGestureActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { drag in
                        if horizontalIntentLocked == nil {
                            let dx = Double(drag.translation.width)
                            let dy = Double(drag.translation.height)
                            if hypot(dx, dy) >= 6.0 {
                                horizontalIntentLocked = MagneticSliderMath.isHorizontalDragIntent(dx: dx, dy: dy)
                            }
                        }
                        guard horizontalIntentLocked == true else { return }
                        applyLocation(x: drag.location.x, usableWidth: usableWidth)
                    }
                    .onEnded { _ in
                        horizontalIntentLocked = nil
                    }
            )
            .simultaneousGesture(
                SpatialTapGesture(coordinateSpace: .local)
                    .onEnded { tap in
                        applyLocation(x: tap.location.x, usableWidth: usableWidth)
                    }
            )
        }
        .frame(height: showMilestoneLabels ? 44 : 28)
        .focusable()
        .focused($isFocused)
        .onKeyPress(.leftArrow) {
            adjust(by: -step)
            return .handled
        }
        .onKeyPress(.downArrow) {
            adjust(by: -step)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            adjust(by: step)
            return .handled
        }
        .onKeyPress(.upArrow) {
            adjust(by: step)
            return .handled
        }
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(palette.accent.opacity(0.6), lineWidth: 1.5)
                    .padding(-4)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: isGestureActive) { _, active in
            if !active {
                horizontalIntentLocked = nil
            }
        }
        .accessibilityRepresentation {
            Slider(value: $value, in: range, step: step)
                .accessibilityLabel(label)
                .accessibilityValue(MagneticSliderMath.formattedPointSize(value))
        }
    }

    private func adjust(by delta: Double) {
        let next = MagneticSliderMath.quantizedValue(
            progress: MagneticSliderMath.progress(
                for: value + delta,
                lowerBound: range.lowerBound,
                upperBound: range.upperBound
            ),
            lowerBound: range.lowerBound,
            upperBound: range.upperBound,
            step: step
        )
        applyValue(next)
    }

    private func applyLocation(x: CGFloat, usableWidth: CGFloat) {
        let rawProgress = Double((x - thumbRadius) / usableWidth)
        let next = MagneticSliderMath.quantizedValue(
            progress: rawProgress,
            lowerBound: range.lowerBound,
            upperBound: range.upperBound,
            step: step
        )
        applyValue(next)
    }

    private func applyValue(_ next: Double) {
        guard abs(next - value) > 0.001 else { return }
        if MagneticSliderMath.crossedMilestone(from: value, to: next, milestones: milestones) != nil {
            Haptics.actionThreshold()
        } else {
            Haptics.subtleSelection()
        }
        value = next
    }
}

struct EditorialPrimaryCTAButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 12
    var isCapsule: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let activePress = isEnabled && configuration.isPressed
        let keylineColor = Color.white.opacity(isEnabled ? (activePress ? 0.34 : 0.22) : 0.08)
        configuration.label
            .overlay {
                if isCapsule {
                    Capsule()
                        .strokeBorder(keylineColor, lineWidth: 1)
                        .allowsHitTesting(false)
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(keylineColor, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(activePress && !reduceMotion ? 0.975 : 1.0)
            .opacity(isEnabled ? (activePress ? 0.93 : 1.0) : 0.42)
            .animation(ClassicMotion.feedback(reduceMotion: reduceMotion), value: activePress)
    }
}

struct EditorialStaggerModifier: ViewModifier {
    let index: Int
    var stepDelay: Double = 0.038

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false

    func body(content: Content) -> some View {
        content
            .opacity((reduceMotion || revealed) ? 1.0 : 0.0)
            .offset(y: (reduceMotion || revealed) ? 0.0 : 6.0)
            .onAppear {
                guard !revealed else { return }
                if reduceMotion {
                    revealed = true
                    return
                }
                let delay = Double(max(0, index)) * stepDelay
                withAnimation(ClassicMotion.enter(reduceMotion: false).delay(delay)) {
                    revealed = true
                }
            }
            .onChange(of: reduceMotion) { _, reduced in
                if reduced {
                    revealed = true
                }
            }
    }
}

extension View {
    func editorialStagger(index: Int, stepDelay: Double = 0.038) -> some View {
        modifier(EditorialStaggerModifier(index: index, stepDelay: stepDelay))
    }
}
