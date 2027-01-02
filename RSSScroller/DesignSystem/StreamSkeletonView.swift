import RSSScrollerCore
import SwiftUI

/// Layout-matched skeleton loader shown on empty initial stream loads instead of a blank spinner.
/// Decorative shapes are hidden from VoiceOver and pulse animation respects Reduce Motion.
struct StreamSkeletonView: View {
    let viewMode: FeedViewMode
    let density: ViewDensity
    let isNarrow: Bool

    @Environment(\.classicPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    private var margin: CGFloat { ClassicLayout.pageMargin(isNarrow: isNarrow) }
    private var compact: Bool { density == .compact }

    var body: some View {
        VStack(alignment: .leading, spacing: viewMode == .cards ? ClassicSpace.md : 0) {
            if viewMode == .cards {
                ForEach(0..<3, id: \.self) { idx in
                    cardSkeleton(showMedia: idx != 2)
                }
            } else if viewMode == .titleOnly {
                ForEach(0..<8, id: \.self) { _ in
                    titleOnlySkeleton
                }
            } else {
                ForEach(0..<5, id: \.self) { idx in
                    magazineSkeleton(showThumb: idx != 3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, viewMode == .cards ? margin : 0)
        .padding(.top, viewMode == .cards ? ClassicSpace.md : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading stories")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    private var boneColor: Color {
        let base = palette.elevatedBackground
        return reduceMotion ? base : base.opacity(pulse ? 0.55 : 1.0)
    }

    private func bone(width: CGFloat? = nil, height: CGFloat, radius: CGFloat = 6) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(boneColor)
            .frame(maxWidth: width == nil ? .infinity : width, minHeight: height, maxHeight: height)
            .accessibilityHidden(true)
    }

    private func cardSkeleton(showMedia: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if showMedia {
                Rectangle()
                    .fill(boneColor)
                    .frame(height: isNarrow ? 116 : 156)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: ClassicSpace.xs) {
                HStack(spacing: ClassicSpace.xs) {
                    bone(width: 96, height: 10, radius: 4)
                    Spacer()
                    bone(width: 32, height: 10, radius: 4)
                }
                bone(height: 16)
                bone(width: isNarrow ? 210 : 280, height: 16)
                bone(width: isNarrow ? 170 : 240, height: 12, radius: 4)
            }
            .padding(ClassicLayout.cardInset(isCompact: isNarrow))
        }
        .background(palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.75)
        }
    }

    private func magazineSkeleton(showThumb: Bool) -> some View {
        HStack(alignment: .top, spacing: ClassicSpace.sm) {
            VStack(alignment: .leading, spacing: ClassicSpace.xs) {
                HStack(spacing: ClassicSpace.xs) {
                    bone(width: 92, height: 10, radius: 4)
                    Spacer()
                    bone(width: 28, height: 10, radius: 4)
                }
                bone(height: compact ? 14 : 16)
                bone(width: isNarrow ? 185 : 260, height: compact ? 14 : 16)
                bone(width: isNarrow ? 150 : 220, height: 11, radius: 4)
            }
            if showThumb {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(boneColor)
                    .frame(width: isNarrow ? 58 : 80, height: isNarrow ? 58 : 80)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, margin)
        .padding(.vertical, isNarrow ? ClassicSpace.sm : ClassicSpace.md)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.5)
                .padding(.leading, margin)
        }
    }

    private var titleOnlySkeleton: some View {
        HStack(alignment: .top, spacing: ClassicSpace.xs) {
            bone(width: 3, height: compact ? 28 : 34, radius: 2)
            VStack(alignment: .leading, spacing: ClassicSpace.xs) {
                bone(height: 15)
                bone(width: isNarrow ? 180 : 240, height: 15)
                bone(width: 110, height: 10, radius: 4)
            }
        }
        .padding(.horizontal, margin)
        .padding(.vertical, compact ? ClassicSpace.xs : ClassicSpace.sm)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.5)
                .padding(.leading, margin + 12)
        }
    }
}

/// Layout-matched comment-tree skeleton shown while loading HN/Reddit discussions.
struct DiscussionSkeletonView: View {
    @Environment(\.classicPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    private var boneColor: Color {
        let base = palette.elevatedBackground
        return reduceMotion ? base : base.opacity(pulse ? 0.55 : 1.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ClassicSpace.sm) {
            ForEach(Array([0, 1, 1, 0, 1].enumerated()), id: \.offset) { _, depth in
                VStack(alignment: .leading, spacing: ClassicSpace.xs) {
                    HStack(spacing: ClassicSpace.xs) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(boneColor)
                            .frame(width: 84, height: 10)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(boneColor)
                            .frame(width: 36, height: 10)
                        Spacer()
                    }
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(boneColor)
                        .frame(height: 13)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(boneColor)
                        .frame(width: depth == 0 ? 250 : 190, height: 13)
                }
                .padding(ClassicSpace.sm)
                .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.75)
                }
                .padding(.leading, CGFloat(depth) * ClassicSpace.md)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ClassicSpace.md)
        .padding(.top, ClassicSpace.sm)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.background)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading comments")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}
