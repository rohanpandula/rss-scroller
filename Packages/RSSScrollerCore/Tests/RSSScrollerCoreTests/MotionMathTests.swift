import Testing
@testable import RSSScrollerCore

struct MotionMathTests {
    @Test func photoInspectorClampsScaleAndOffset() {
        #expect(PhotoInspectorMath.clampedScale(0.4) == 1.0)
        #expect(PhotoInspectorMath.clampedScale(2.2) == 2.2)
        #expect(PhotoInspectorMath.clampedScale(6.0) == 3.5)

        let unzoomed = PhotoInspectorMath.clampedOffset(x: 120, y: -90, containerWidth: 400, containerHeight: 600, scale: 1.0)
        #expect(unzoomed.x == 0 && unzoomed.y == 0)

        let zoomed = PhotoInspectorMath.clampedOffset(x: 350, y: -450, containerWidth: 400, containerHeight: 600, scale: 2.0)
        #expect(zoomed.x == 200 && zoomed.y == -300)

        // 16:9 image aspect-fitted into 400x800 portrait viewport -> fitted size 400x225
        // At 3.5x zoom -> scaled size 1400x787.5 -> maxX = (1400-400)/2 = 500, maxY = 0
        let mismatched = PhotoInspectorMath.clampedOffset(
            x: 900,
            y: 1000,
            containerWidth: 400,
            containerHeight: 800,
            scale: 3.5,
            imageWidth: 1600,
            imageHeight: 900
        )
        #expect(mismatched.x == 500 && mismatched.y == 0)

        let invalid = PhotoInspectorMath.clampedOffset(x: 50, y: 50, containerWidth: 0, containerHeight: -10, scale: 2.0)
        #expect(invalid.x == 0 && invalid.y == 0)
    }

    @Test func magneticSliderPreservesEveryHalfPointStep() {
        let lower = 13.0
        let upper = 24.0
        var seen = Set<Double>()
        var expected = lower
        while expected <= upper + 0.0001 {
            let p = MagneticSliderMath.progress(for: expected, lowerBound: lower, upperBound: upper)
            let q = MagneticSliderMath.quantizedValue(progress: p, lowerBound: lower, upperBound: upper, step: 0.5)
            #expect(abs(q - expected) < 0.0001)
            seen.insert(q)
            expected += 0.5
        }
        #expect(seen.count == 23)
    }

    @Test func magneticSliderDetectsMilestoneCrossingsBothWays() {
        let milestones = [14.0, 16.0, 18.0, 20.0, 22.0]
        #expect(MagneticSliderMath.crossedMilestone(from: 15.5, to: 16.0, milestones: milestones) == 16.0)
        #expect(MagneticSliderMath.crossedMilestone(from: 15.5, to: 16.5, milestones: milestones) == 16.0)
        #expect(MagneticSliderMath.crossedMilestone(from: 18.5, to: 18.0, milestones: milestones) == 18.0)
        #expect(MagneticSliderMath.crossedMilestone(from: 20.5, to: 19.5, milestones: milestones) == 20.0)
        #expect(MagneticSliderMath.crossedMilestone(from: 16.5, to: 17.5, milestones: milestones) == nil)
        #expect(MagneticSliderMath.crossedMilestone(from: 16.0, to: 16.0, milestones: milestones) == nil)
    }

    @Test func magneticSliderDragIntentAndFormatting() {
        #expect(MagneticSliderMath.isHorizontalDragIntent(dx: 10, dy: 4) == true)
        #expect(MagneticSliderMath.isHorizontalDragIntent(dx: -8, dy: 3) == true)
        #expect(MagneticSliderMath.isHorizontalDragIntent(dx: 4, dy: 18) == false)
        #expect(MagneticSliderMath.isHorizontalDragIntent(dx: 3, dy: 1) == false)

        #expect(MagneticSliderMath.formattedPointSize(16.0) == "16pt")
        #expect(MagneticSliderMath.formattedPointSize(16.5) == "16.5pt")
    }

    @Test func dotMatrixOpacityRespectsReduceMotionAndBounds() {
        #expect(DotMatrixMath.cellOpacity(row: 1, col: 1, phase: 0.2, reduceMotion: true) == 0.85)
        #expect(DotMatrixMath.cellOpacity(row: 0, col: 0, phase: 0.2, reduceMotion: true) == 0.42)
        #expect(DotMatrixMath.cellOpacity(row: 1, col: 1, phase: -1.0, reduceMotion: false) == 0.85)

        for step in 0...20 {
            let phase = Double(step) / 20.0
            for row in 0..<3 {
                for col in 0..<3 {
                    let opacity = DotMatrixMath.cellOpacity(row: row, col: col, phase: phase, reduceMotion: false)
                    #expect(opacity >= 0.199 && opacity <= 0.951)
                }
            }
        }
    }
}
