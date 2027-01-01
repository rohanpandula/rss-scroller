import Foundation

public enum PhotoInspectorMath: Sendable {
    public static func clampedScale(_ raw: Double, min minScale: Double = 1.0, max maxScale: Double = 3.5) -> Double {
        guard raw.isFinite else { return minScale }
        return Swift.min(Swift.max(raw, minScale), maxScale)
    }

    public static func clampedOffset(
        x: Double,
        y: Double,
        containerWidth: Double,
        containerHeight: Double,
        scale: Double,
        imageWidth: Double? = nil,
        imageHeight: Double? = nil
    ) -> (x: Double, y: Double) {
        guard scale.isFinite, scale > 1.0, containerWidth > 0, containerHeight > 0 else {
            return (0, 0)
        }
        let fittedWidth: Double
        let fittedHeight: Double
        if let iw = imageWidth, let ih = imageHeight, iw.isFinite, ih.isFinite, iw > 0, ih > 0 {
            let imageAspect = iw / ih
            let containerAspect = containerWidth / containerHeight
            if imageAspect > containerAspect {
                fittedWidth = containerWidth
                fittedHeight = containerWidth / imageAspect
            } else {
                fittedHeight = containerHeight
                fittedWidth = containerHeight * imageAspect
            }
        } else {
            fittedWidth = containerWidth
            fittedHeight = containerHeight
        }
        let maxX = Swift.max(0, (fittedWidth * scale - containerWidth) / 2.0)
        let maxY = Swift.max(0, (fittedHeight * scale - containerHeight) / 2.0)
        let clampedX = x.isFinite ? Swift.min(Swift.max(x, -maxX), maxX) : 0
        let clampedY = y.isFinite ? Swift.min(Swift.max(y, -maxY), maxY) : 0
        return (clampedX, clampedY)
    }
}

public enum MagneticSliderMath: Sendable {
    public static func progress(for value: Double, lowerBound: Double, upperBound: Double) -> Double {
        guard upperBound > lowerBound, value.isFinite else { return 0 }
        let raw = (value - lowerBound) / (upperBound - lowerBound)
        return Swift.min(Swift.max(raw, 0), 1)
    }

    /// Quantizes continuous progress to the nearest `step` without snapping/hijacking to milestones.
    public static func quantizedValue(
        progress: Double,
        lowerBound: Double,
        upperBound: Double,
        step: Double
    ) -> Double {
        guard upperBound > lowerBound else { return lowerBound }
        let clampedProgress = progress.isFinite ? Swift.min(Swift.max(progress, 0), 1) : 0
        let raw = lowerBound + clampedProgress * (upperBound - lowerBound)
        guard step > 0, step.isFinite else {
            return Swift.min(Swift.max(raw, lowerBound), upperBound)
        }
        let snapped = (raw / step).rounded() * step
        return Swift.min(Swift.max(snapped, lowerBound), upperBound)
    }

    /// Returns a milestone that was landed on or crossed between `oldValue` and `newValue`.
    public static func crossedMilestone(
        from oldValue: Double,
        to newValue: Double,
        milestones: [Double],
        tolerance: Double = 0.001
    ) -> Double? {
        guard abs(newValue - oldValue) > tolerance else { return nil }
        let movingUp = newValue > oldValue
        let ordered = movingUp ? milestones.sorted() : milestones.sorted(by: >)
        for milestone in ordered {
            if movingUp {
                if oldValue < milestone - tolerance && newValue >= milestone - tolerance {
                    return milestone
                }
            } else {
                if oldValue > milestone + tolerance && newValue <= milestone + tolerance {
                    return milestone
                }
            }
        }
        return nil
    }

    public static func isHorizontalDragIntent(dx: Double, dy: Double, minimumDistance: Double = 6.0) -> Bool {
        guard dx.isFinite, dy.isFinite else { return false }
        return hypot(dx, dy) >= minimumDistance && abs(dx) >= abs(dy)
    }

    public static func formattedPointSize(_ value: Double) -> String {
        guard value.isFinite else { return "0pt" }
        let rounded = value.rounded()
        if abs(value - rounded) < 0.05 {
            return "\(Int(rounded))pt"
        }
        return String(format: "%.1fpt", value)
    }
}

public enum DotMatrixMath: Sendable {
    public static func cellOpacity(row: Int, col: Int, phase: Double, reduceMotion: Bool) -> Double {
        if reduceMotion || !phase.isFinite || phase < 0 {
            return (row == 1 && col == 1) ? 0.85 : 0.42
        }
        let shifted = (phase - Double(row + col) * 0.11 + 1.0).truncatingRemainder(dividingBy: 1.0)
        let d = shifted < 0 ? shifted + 1.0 : shifted
        if d < 0.36 {
            return 0.20 + (d / 0.36) * 0.75
        }
        if d < 0.72 {
            return 0.95 - ((d - 0.36) / 0.36) * 0.75
        }
        return 0.20
    }
}
