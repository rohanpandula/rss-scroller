import Foundation

public enum DuoHingeStatus: String, Codable, Sendable, Equatable {
    case unknown
    case closed
    case partiallyOpen
    case fullyOpen

    public var displayName: String {
        switch self {
        case .unknown: "Unknown / Non-foldable"
        case .closed: "Closed"
        case .partiallyOpen: "Partially Open"
        case .fullyOpen: "Fully Open"
        }
    }
}

public enum DuoFormFactor: String, Codable, Sendable, Equatable {
    case phoneCompact
    case duoCover
    case duoUnfolded
    case duoTabletop
    case padRegular
    case macDesktop

    public var displayName: String {
        switch self {
        case .phoneCompact: "iPhone"
        case .duoCover: "iPhone Duo Cover"
        case .duoUnfolded: "iPhone Duo Unfolded"
        case .duoTabletop: "iPhone Duo Tabletop"
        case .padRegular: "iPad"
        case .macDesktop: "macOS"
        }
    }
}

public struct DuoLayoutMetrics: Sendable, Equatable {
    public let width: Double
    public let height: Double
    public let isCompactWidth: Bool
    public let isCompactHeight: Bool
    public let hingeStatus: DuoHingeStatus
    public let hingeAngleRadians: Double?
    public let formFactor: DuoFormFactor
    public let usesSplitReaderPane: Bool
    public let supportsSplitDiscussion: Bool
    public let usesThreeColumnLayout: Bool
    public let usesTabletopSplit: Bool
    public let usesCoverQuickRail: Bool
    public let hingeGutterWidth: Double
    public let sidebarWidth: Double
    public let leftPaneWidth: Double
    public let readableContentMaxWidth: Double
    public let horizontalCardSwipeThreshold: Double

    public static let defaultReadableContentMaxWidth: Double = 720.0

    public static func derive(
        width: Double,
        height: Double,
        isCompactWidth: Bool,
        isCompactHeight: Bool,
        isPadIdiom: Bool = false,
        isMacIdiom: Bool = false,
        hingeStatus: DuoHingeStatus = .unknown,
        hingeAngleRadians: Double? = nil
    ) -> DuoLayoutMetrics {
        let safeW = (width.isFinite && width >= 1) ? width : 1
        let safeH = (height.isFinite && height >= 1) ? height : 1
        let aspect = safeW / safeH

        let isCompactStandPosture = !isPadIdiom && !isMacIdiom && isCompactHeight && safeW >= 480 && safeH <= 460
        let isPartiallyOpenHinge = !isPadIdiom && !isMacIdiom && hingeStatus == .partiallyOpen

        let formFactor: DuoFormFactor
        if isMacIdiom {
            formFactor = .macDesktop
        } else if isPadIdiom {
            formFactor = .padRegular
        } else if isPartiallyOpenHinge || isCompactStandPosture {
            formFactor = .duoTabletop
        } else if isCompactWidth && (safeW <= 360 || aspect <= 0.44 || hingeStatus == .closed) {
            formFactor = .duoCover
        } else if !isCompactWidth && ((safeW < 940 && aspect >= 0.78 && aspect <= 1.28) || hingeStatus == .fullyOpen) {
            formFactor = .duoUnfolded
        } else if isCompactWidth {
            formFactor = .phoneCompact
        } else {
            formFactor = .padRegular
        }

        let usesTabletopSplit = (formFactor == .duoTabletop)
        let usesCoverQuickRail = (formFactor == .duoCover)

        // Big screens dedicate 100% of the viewport to the magazine overview (no dead empty reader pane).
        // Stories open full-screen, while HN & Reddit discussions offer Side-by-Side (Comments + Article).
        let usesSplitReaderPane = false

        let supportsSplitDiscussion: Bool = {
            switch formFactor {
            case .macDesktop:
                return safeW >= 760
            case .padRegular:
                return !isCompactWidth && safeW >= 680
            case .duoUnfolded:
                return !isCompactWidth && safeW >= 680
            default:
                return false
            }
        }()

        let usesThreeColumnLayout: Bool = {
            switch formFactor {
            case .macDesktop:
                return safeW >= 960
            case .padRegular:
                return !isCompactWidth && safeW >= 1080
            default:
                return false
            }
        }()

        let hingeGutterWidth: Double = {
            switch formFactor {
            case .duoUnfolded: 24.0
            case .duoTabletop: 20.0
            default: 0.0
            }
        }()

        let sidebarWidth: Double = {
            switch formFactor {
            case .macDesktop: 244.0
            case .padRegular: safeW < 1200 ? 248.0 : 272.0
            default: min(300.0, safeW * 0.82)
            }
        }()

        let leftPaneWidth: Double = {
            switch formFactor {
            case .duoUnfolded:
                return max(260.0, (safeW - hingeGutterWidth) / 2.0)
            case .macDesktop:
                if usesThreeColumnLayout {
                    return min(380.0, max(300.0, (safeW - sidebarWidth) * 0.36))
                } else if usesSplitReaderPane {
                    return min(380.0, max(300.0, safeW * 0.34))
                }
                return safeW
            case .padRegular:
                if usesThreeColumnLayout {
                    return min(368.0, max(320.0, (safeW - sidebarWidth) * 0.37))
                } else if usesSplitReaderPane {
                    return min(360.0, max(310.0, safeW * 0.41))
                }
                return safeW
            default:
                return safeW
            }
        }()

        let horizontalCardSwipeThreshold = max(52.0, min(105.0, safeW * 0.25))

        return DuoLayoutMetrics(
            width: safeW,
            height: safeH,
            isCompactWidth: isCompactWidth,
            isCompactHeight: isCompactHeight,
            hingeStatus: hingeStatus,
            hingeAngleRadians: hingeAngleRadians,
            formFactor: formFactor,
            usesSplitReaderPane: usesSplitReaderPane,
            supportsSplitDiscussion: supportsSplitDiscussion,
            usesThreeColumnLayout: usesThreeColumnLayout,
            usesTabletopSplit: usesTabletopSplit,
            usesCoverQuickRail: usesCoverQuickRail,
            hingeGutterWidth: hingeGutterWidth,
            sidebarWidth: sidebarWidth,
            leftPaneWidth: leftPaneWidth,
            readableContentMaxWidth: defaultReadableContentMaxWidth,
            horizontalCardSwipeThreshold: horizontalCardSwipeThreshold
        )
    }
}
