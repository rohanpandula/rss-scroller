import SwiftUI
import RSSScrollerCore

struct ClassicPalette: Sendable {
    let accent: Color
    let accentSoft: Color
    let background: Color
    let drawerBackground: Color
    let drawerSelected: Color
    let cardBackground: Color
    let elevatedBackground: Color
    let hairline: Color
    let titleUnread: Color
    let titleRead: Color
    let snippet: Color
    let metadata: Color
    let badgeBackground: Color
    let badgeText: Color
    let scrim: Color
    let isDark: Bool

    static let light = ClassicPalette(
        accent: Color(hex: 0x2BB24C),
        accentSoft: Color(hex: 0x2BB24C).opacity(0.12),
        background: Color(hex: 0xFFFFFF),
        drawerBackground: Color(hex: 0xF5F6F7),
        drawerSelected: Color(hex: 0xE8ECEE),
        cardBackground: Color(hex: 0xFFFFFF),
        elevatedBackground: Color(hex: 0xF7F8F9),
        hairline: Color(hex: 0xE6E8EB),
        titleUnread: Color(hex: 0x1A1D1F),
        titleRead: Color(hex: 0x8C959C),
        snippet: Color(hex: 0x566068),
        metadata: Color(hex: 0x828B92),
        badgeBackground: Color(hex: 0xEBECEE),
        badgeText: Color(hex: 0x525B62),
        scrim: Color.black.opacity(0.32),
        isDark: false
    )

    static let dark = ClassicPalette(
        accent: Color(hex: 0x30C454),
        accentSoft: Color(hex: 0x30C454).opacity(0.16),
        background: Color(hex: 0x16181A),
        drawerBackground: Color(hex: 0x101214),
        drawerSelected: Color(hex: 0x202428),
        cardBackground: Color(hex: 0x1D2023),
        elevatedBackground: Color(hex: 0x23272B),
        hairline: Color(hex: 0x2B3036),
        titleUnread: Color(hex: 0xF1F3F5),
        titleRead: Color(hex: 0x6E767E),
        snippet: Color(hex: 0xA4AEB6),
        metadata: Color(hex: 0x7A848C),
        badgeBackground: Color(hex: 0x282D32),
        badgeText: Color(hex: 0xBAC2C8),
        scrim: Color.black.opacity(0.55),
        isDark: true
    )

    static let oledBlack = ClassicPalette(
        accent: Color(hex: 0x30C454),
        accentSoft: Color(hex: 0x30C454).opacity(0.18),
        background: Color.black,
        drawerBackground: Color(hex: 0x050506),
        drawerSelected: Color(hex: 0x14171A),
        cardBackground: Color(hex: 0x0A0B0D),
        elevatedBackground: Color(hex: 0x141619),
        hairline: Color(hex: 0x1F2327),
        titleUnread: Color(hex: 0xF4F6F8),
        titleRead: Color(hex: 0x626A71),
        snippet: Color(hex: 0x9CA6AE),
        metadata: Color(hex: 0x727C84),
        badgeBackground: Color(hex: 0x1C2024),
        badgeText: Color(hex: 0xB4BDC4),
        scrim: Color.black.opacity(0.70),
        isDark: true
    )

    static func resolve(mode: ClassicThemeMode, systemScheme: ColorScheme) -> ClassicPalette {
        switch mode {
        case .light: .light
        case .dark: .dark
        case .oledBlack: .oledBlack
        case .system: systemScheme == .dark ? .dark : .light
        }
    }
}

private struct ClassicPaletteKey: EnvironmentKey {
    static let defaultValue: ClassicPalette = .dark
}

extension EnvironmentValues {
    var classicPalette: ClassicPalette {
        get { self[ClassicPaletteKey.self] }
        set { self[ClassicPaletteKey.self] = newValue }
    }
}

// MARK: - Canonical 8pt Spacing Scale & Layout Tokens

enum ClassicSpace {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12   // Deliberate compact exception for ~350pt Duo Cover
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
    static let xl: CGFloat = 32
}

enum ClassicLayout {
    static func pageMargin(isNarrow: Bool) -> CGFloat {
        isNarrow ? ClassicSpace.sm : ClassicSpace.md
    }

    static func cardInset(isCompact: Bool) -> CGFloat {
        isCompact ? ClassicSpace.sm : ClassicSpace.md
    }

    static let groupInner: CGFloat = ClassicSpace.xs
    static let groupGap: CGFloat = ClassicSpace.lg
    static let controlCompact: CGFloat = 44
    static let controlPrimary: CGFloat = 48
}

extension View {
    /// Expands a compact visual control's interactive tap region to at least 44x44pt.
    func classicHitSlop(
        minWidth: CGFloat = ClassicLayout.controlCompact,
        minHeight: CGFloat = ClassicLayout.controlCompact,
        alignment: Alignment = .center
    ) -> some View {
        frame(minWidth: minWidth, minHeight: minHeight, alignment: alignment)
            .contentShape(Rectangle())
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

enum ClassicTypography {
    static func readerFont(family: ReaderFontFamily, size: Double, weight: Font.Weight = .regular, italic: Bool = false) -> Font {
        var font: Font
        switch family {
        case .sanFrancisco:
            font = .system(size: size, weight: weight, design: .default)
        case .newYork:
            font = .system(size: size, weight: weight, design: .serif)
        case .georgia:
            let name = weight == .bold || weight == .semibold ? "Georgia-Bold" : (italic ? "Georgia-Italic" : "Georgia")
            font = .custom(name, size: size)
        case .palatino:
            let name = weight == .bold || weight == .semibold ? "Palatino-Bold" : (italic ? "Palatino-Italic" : "Palatino-Roman")
            font = .custom(name, size: size)
        case .avenir:
            let name = weight == .bold || weight == .semibold ? "AvenirNext-DemiBold" : (italic ? "AvenirNext-Italic" : "AvenirNext-Regular")
            font = .custom(name, size: size)
        }
        if italic && (family == .sanFrancisco || family == .newYork) {
            font = font.italic()
        }
        return font
    }

    static func cardHeadline(compact: Bool) -> Font {
        .system(size: compact ? 15.5 : 17, weight: .semibold, design: .default)
    }

    static func titleOnlyHeadline(compact: Bool) -> Font {
        .system(size: compact ? 15 : 16.5, weight: .medium, design: .default)
    }
}

// MARK: - Apple HIG Liquid Glass Chrome (iOS 26+ with Material Fallback)

/// Applies native iOS 26 Liquid Glass strictly to floating chrome (pills, rails, toolbars, toasts).
/// Reading surfaces (articles, cards, lists) remain crisp opaque paper/dark/OLED for maximum legibility.
struct ClassicGlassChromeModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.classicPalette) private var palette

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            let style: Glass = interactive
                ? .regular.tint(palette.elevatedBackground.opacity(palette.isDark ? 0.65 : 0.45)).interactive()
                : .regular.tint(palette.elevatedBackground.opacity(palette.isDark ? 0.65 : 0.45))
            content.glassEffect(style, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(palette.hairline.opacity(0.75), lineWidth: 0.75))
        }
        #else
        content
            .background(palette.elevatedBackground.opacity(0.94), in: shape)
            .overlay(shape.strokeBorder(palette.hairline.opacity(0.9), lineWidth: 0.85))
        #endif
    }
}

extension View {
    func classicGlassChrome<S: InsettableShape>(in shape: S = Capsule(), interactive: Bool = false) -> some View {
        modifier(ClassicGlassChromeModifier(shape: shape, interactive: interactive))
    }
}

/// Groups neighboring Liquid Glass controls so iOS 26 blends/morphs them cleanly.
struct ClassicGlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}
