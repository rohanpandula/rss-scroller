import RSSScrollerCore
import SwiftUI

@main
struct RSSScrollerApp: App {
    @State private var store: ScrollerStore
    #if DEBUG
    private let didLoadLiveAudit: Bool
    #endif

    init() {
        #if DEBUG && os(macOS)
        UXAuditRunner.runIfRequested()
        #endif
        let initialStore = ScrollerStore()
        #if DEBUG
        didLoadLiveAudit = LiveAuditLoader.applyIfPresent(to: initialStore)
        #endif
        _store = State(initialValue: initialStore)
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            rootContent
                .frame(minWidth: 860, minHeight: 580)
        }
        .defaultSize(width: 1280, height: 840)
        .commands {
            CommandMenu("Feeds") {
                Button("Add Feed…") { store.isShowingAddFeed = true }
                    .keyboardShortcut("n", modifiers: .command)
                Button("Refresh All Feeds") { Task { await store.syncAll(triggerServerRefresh: true) } }
                    .keyboardShortcut("r", modifiers: .command)
                Button("Organize & OPML…") { store.isShowingOrganize = true }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Divider()
                Button("Triage Mode") { store.isShowingTriage = true }
                    .keyboardShortcut("t", modifiers: .command)
                Button("Following") { store.isShowingFollowing = true }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Button("Alerts") { store.isShowingAlerts = true }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
            }
            CommandMenu("View") {
                Button("Title-Only") { store.preferences.defaultView = .titleOnly }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Magazine") { store.preferences.defaultView = .magazine }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Cards") { store.preferences.defaultView = .cards }
                    .keyboardShortcut("3", modifiers: .command)
                Button("Full Articles") { store.preferences.defaultView = .fullArticles }
                    .keyboardShortcut("4", modifiers: .command)
                Divider()
                Button("Quick Jump…") {
                    NotificationCenter.default.post(name: .rssScrollerOpenCommandPalette, object: nil)
                }
                .keyboardShortcut("k", modifiers: .command)
                Button("Search Stream") { store.toggleSearch() }
                    .keyboardShortcut("f", modifiers: .command)
                Toggle("Dedupe Across Feeds", isOn: Binding(
                    get: { store.preferences.dedupeEnabled },
                    set: { store.preferences.dedupeEnabled = $0 }
                ))
            }
            CommandMenu("Story") {
                Button("Next Story") { stepStory(by: 1) }
                    .keyboardShortcut("j", modifiers: [])
                Button("Previous Story") { stepStory(by: -1) }
                    .keyboardShortcut("k", modifiers: [])
                Button("Toggle Read / Unread") {
                    if let id = store.activeReaderEntryID { store.toggleReadStatus(for: id) }
                }
                .keyboardShortcut("m", modifiers: [])
                Button("Save for Later") {
                    if let id = store.activeReaderEntryID { store.toggleBookmark(for: id) }
                }
                .keyboardShortcut("s", modifiers: [])
                Button("Open Original in Browser") {
                    if let id = store.activeReaderEntryID,
                       let entry = store.allCachedEntriesByID[id] ?? store.entries.first(where: { $0.id == id }),
                       let url = URL(string: entry.url) {
                        PlatformBrowser.open(url)
                    }
                }
                .keyboardShortcut("v", modifiers: [])
                Button("Ask About Story") {
                    if let id = store.activeReaderEntryID { store.openAsk(for: id) }
                }
                .keyboardShortcut("a", modifiers: [])
                Divider()
                Button("Mark All Read") { store.requestMarkAllRead() }
                    .keyboardShortcut("a", modifiers: [.shift])
                Button("Mark All Read (Cmd+Shift+R)") { store.requestMarkAllRead() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }

        Settings {
            ThemedSceneHost(store: store) {
                SettingsView()
                    .frame(minWidth: 520, minHeight: 540)
            }
        }
        #else
        WindowGroup {
            rootContent
        }
        #endif
    }

    private var rootContent: some View {
        ThemedSceneHost(store: store) {
            DuoAdaptiveLayoutReader { _ in
                ClassicRootShellView()
            }
            .task {
                #if DEBUG
                if didLoadLiveAudit {
                    return
                }
                #endif
                await store.bootstrap()
            }
            .onOpenURL { url in
                store.handleDeepLink(url)
            }
        }
    }

    private func stepStory(by delta: Int) {
        let list = store.collapsedEntries(from: store.entries)
        guard !list.isEmpty else { return }
        if let id = store.activeReaderEntryID, let idx = list.firstIndex(where: { $0.id == id }) {
            let next = idx + delta
            if list.indices.contains(next) {
                store.openArticle(list[next], within: list)
            }
        } else if let first = list.first {
            store.openArticle(first, within: list)
        }
    }
}

private struct ThemedSceneHost<Content: View>: View {
    let store: ScrollerStore
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let palette = ClassicPalette.resolve(mode: store.preferences.themeMode, systemScheme: systemScheme)
        content()
            .environment(store)
            .environment(\.classicPalette, palette)
            .preferredColorScheme(preferredColorScheme)
            .tint(palette.accent)
    }

    private var preferredColorScheme: ColorScheme? {
        switch store.preferences.themeMode {
        case .light: .light
        case .dark, .oledBlack: .dark
        case .system: nil
        }
    }
}
