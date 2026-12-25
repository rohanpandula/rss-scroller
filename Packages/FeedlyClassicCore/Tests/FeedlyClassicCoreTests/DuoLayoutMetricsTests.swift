import XCTest
@testable import FeedlyClassicCore

final class DuoLayoutMetricsTests: XCTestCase {
    func testDuoCoverPosture() {
        let m = DuoLayoutMetrics.derive(
            width: 340,
            height: 840,
            isCompactWidth: true,
            isCompactHeight: false,
            isPadIdiom: false,
            hingeStatus: .closed,
            hingeAngleRadians: 0.0
        )
        XCTAssertEqual(m.formFactor, .duoCover)
        XCTAssertTrue(m.usesCoverQuickRail)
        XCTAssertFalse(m.usesSplitReaderPane)
        XCTAssertFalse(m.usesThreeColumnLayout)
        XCTAssertFalse(m.usesTabletopSplit)
        XCTAssertEqual(m.hingeGutterWidth, 0.0)
        XCTAssertEqual(m.horizontalCardSwipeThreshold, 85.0, accuracy: 0.1)
    }

    func testDuoUnfoldedFoldAlignedSplit() {
        let m = DuoLayoutMetrics.derive(
            width: 780,
            height: 840,
            isCompactWidth: false,
            isCompactHeight: false,
            isPadIdiom: false,
            hingeStatus: .fullyOpen,
            hingeAngleRadians: .pi
        )
        XCTAssertEqual(m.formFactor, .duoUnfolded)
        XCTAssertTrue(m.usesSplitReaderPane)
        XCTAssertFalse(m.usesThreeColumnLayout)
        XCTAssertFalse(m.usesCoverQuickRail)
        XCTAssertFalse(m.usesTabletopSplit)
        XCTAssertEqual(m.hingeGutterWidth, 24.0)
        XCTAssertEqual(m.leftPaneWidth, 378.0, accuracy: 0.1)
    }

    func testDuoTabletopViaHardwareHinge() {
        let m = DuoLayoutMetrics.derive(
            width: 780,
            height: 840,
            isCompactWidth: false,
            isCompactHeight: false,
            isPadIdiom: false,
            hingeStatus: .partiallyOpen,
            hingeAngleRadians: 1.9
        )
        XCTAssertEqual(m.formFactor, .duoTabletop)
        XCTAssertTrue(m.usesTabletopSplit)
        XCTAssertFalse(m.usesSplitReaderPane)
        XCTAssertEqual(m.hingeGutterWidth, 20.0)
        XCTAssertEqual(m.hingeAngleRadians, 1.9)
    }

    func testDuoStandViaCompactHeight() {
        let m = DuoLayoutMetrics.derive(
            width: 640,
            height: 380,
            isCompactWidth: false,
            isCompactHeight: true,
            isPadIdiom: false,
            hingeStatus: .unknown
        )
        XCTAssertEqual(m.formFactor, .duoTabletop)
        XCTAssertTrue(m.usesTabletopSplit)
        XCTAssertEqual(m.hingeGutterWidth, 20.0)
    }

    func testStandardIPhoneCompact() {
        let m = DuoLayoutMetrics.derive(
            width: 393,
            height: 852,
            isCompactWidth: true,
            isCompactHeight: false,
            isPadIdiom: false
        )
        XCTAssertEqual(m.formFactor, .phoneCompact)
        XCTAssertFalse(m.usesCoverQuickRail)
        XCTAssertFalse(m.usesSplitReaderPane)
        XCTAssertFalse(m.usesThreeColumnLayout)
        XCTAssertFalse(m.usesTabletopSplit)
    }

    func testIPad11PortraitAndLandscapeAndSlideOver() {
        let portrait = DuoLayoutMetrics.derive(
            width: 834,
            height: 1194,
            isCompactWidth: false,
            isCompactHeight: false,
            isPadIdiom: true
        )
        XCTAssertEqual(portrait.formFactor, .padRegular)
        XCTAssertTrue(portrait.usesSplitReaderPane)
        XCTAssertFalse(portrait.usesThreeColumnLayout)
        XCTAssertEqual(portrait.leftPaneWidth, 834 * 0.41, accuracy: 1.0)
        XCTAssertEqual(portrait.hingeGutterWidth, 0.0)

        let landscape = DuoLayoutMetrics.derive(
            width: 1194,
            height: 834,
            isCompactWidth: false,
            isCompactHeight: false,
            isPadIdiom: true
        )
        XCTAssertEqual(landscape.formFactor, .padRegular)
        XCTAssertTrue(landscape.usesSplitReaderPane)
        XCTAssertTrue(landscape.usesThreeColumnLayout)
        XCTAssertEqual(landscape.sidebarWidth, 248.0)

        let slideOver = DuoLayoutMetrics.derive(
            width: 350,
            height: 900,
            isCompactWidth: true,
            isCompactHeight: false,
            isPadIdiom: true
        )
        XCTAssertEqual(slideOver.formFactor, .padRegular)
        XCTAssertFalse(slideOver.usesCoverQuickRail)
        XCTAssertFalse(slideOver.usesSplitReaderPane)
        XCTAssertFalse(slideOver.usesThreeColumnLayout)
    }

    func testMacOSDesktopThreeColumnAndCompactWindow() {
        let wide = DuoLayoutMetrics.derive(
            width: 1280,
            height: 840,
            isCompactWidth: false,
            isCompactHeight: false,
            isMacIdiom: true
        )
        XCTAssertEqual(wide.formFactor, .macDesktop)
        XCTAssertTrue(wide.usesSplitReaderPane)
        XCTAssertTrue(wide.usesThreeColumnLayout)
        XCTAssertEqual(wide.sidebarWidth, 244.0)
        XCTAssertEqual(wide.hingeGutterWidth, 0.0)
        XCTAssertFalse(wide.usesCoverQuickRail)
        XCTAssertFalse(wide.usesTabletopSplit)

        let medium = DuoLayoutMetrics.derive(
            width: 880,
            height: 620,
            isCompactWidth: false,
            isCompactHeight: false,
            isMacIdiom: true
        )
        XCTAssertEqual(medium.formFactor, .macDesktop)
        XCTAssertTrue(medium.usesSplitReaderPane)
        XCTAssertFalse(medium.usesThreeColumnLayout)
    }
}
