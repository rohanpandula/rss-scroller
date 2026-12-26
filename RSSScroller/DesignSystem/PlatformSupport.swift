import Foundation
import SwiftUI

#if canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
public typealias PlatformImage = NSImage
#endif

extension Image {
    init(platformImage: PlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: platformImage)
        #elseif canImport(AppKit)
        self.init(nsImage: platformImage)
        #endif
    }
}

enum PlatformBrowser {
    @MainActor
    static func open(_ url: URL) {
        #if canImport(UIKit)
        UIApplication.shared.open(url)
        #elseif canImport(AppKit)
        NSWorkspace.shared.open(url)
        #endif
    }
}

enum AppDefaults {
    static var rssServerURL: String {
        let raw = (Bundle.main.infoDictionary?["DEFAULT_RSS_URL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !raw.isEmpty && !raw.contains("$(") {
            return raw
        }
        return "http://localhost:8195"
    }

    static var aiServerURL: String {
        let raw = (Bundle.main.infoDictionary?["DEFAULT_AI_URL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !raw.isEmpty && !raw.contains("$(") {
            return raw
        }
        return "http://localhost:8196"
    }
}

extension View {
    @ViewBuilder
    func inlineNavigationBarTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    @ViewBuilder
    func urlTextInputBehavior() -> some View {
        #if os(iOS)
        self.keyboardType(.URL).textInputAutocapitalization(.never)
        #else
        self
        #endif
    }

    @ViewBuilder
    func noAutocapitalization() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never)
        #else
        self
        #endif
    }

    @ViewBuilder
    func popoverAdaptive() -> some View {
        #if os(iOS)
        self.presentationCompactAdaptation(.popover)
        #else
        self
        #endif
    }

    @ViewBuilder
    func plainMenuChrome() -> some View {
        #if os(macOS)
        self.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        #else
        self
        #endif
    }

    @ViewBuilder
    func platformFullScreenOrSheet<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        #if os(iOS)
        self.fullScreenCover(isPresented: isPresented, content: content)
        #else
        self.sheet(isPresented: isPresented) {
            content()
                .frame(minWidth: 720, minHeight: 560)
        }
        #endif
    }

    @ViewBuilder
    func platformFullScreenOrSheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        #if os(iOS)
        self.fullScreenCover(item: item, content: content)
        #else
        self.sheet(item: item) { wrapped in
            content(wrapped)
                .frame(minWidth: 680, minHeight: 520)
        }
        #endif
    }
    @ViewBuilder
    func duoVerticalBarEnabled() -> some View {
        #if os(iOS)
        if #available(iOS 27.1, *) {
            self
                .toolbarVerticalBehavior(.automatic)
                .toolbarVerticalCompressionBehavior(.prefersToolbarItems)
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func duoNavigationSubtitle(_ subtitle: String) -> some View {
        if #available(iOS 26.0, macOS 11.0, *) {
            self.navigationSubtitle(subtitle)
        } else {
            self
        }
    }
}

extension ToolbarContent {
    @ToolbarContentBuilder
    func preferDuoVerticalBar() -> some ToolbarContent {
        #if os(iOS)
        if #available(iOS 27.1, *) {
            self.axisBehavior(.verticalPreferred)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

extension ToolbarItemPlacement {
    static var trailingAdaptive: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }
}
