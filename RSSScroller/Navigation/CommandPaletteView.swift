import RSSScrollerCore
import SwiftUI

extension Notification.Name {
    static let rssScrollerOpenCommandPalette = Notification.Name("com.rohanpandula.rssscroller.openCommandPalette")
}

/// Fast `⌘K` Quick Jump command palette for jumping across feeds, topics, views, and actions.
/// Dismisses cleanly before dispatching actions so sheet-over-sheet transitions never conflict.
struct CommandPaletteView: View {
    @Binding var isPresented: Bool
    let onSelectCommand: (String) -> Void

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics

    @State private var query = ""
    @State private var selectedIndex = 0
    @FocusState private var isSearchFocused: Bool

    private var showShortcutHints: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    private var allItems: [CommandPaletteItem] {
        var items: [CommandPaletteItem] = [
            CommandPaletteItem(id: "dest:today", title: "Today", subtitle: "Recent unread stories", category: "Destination", systemImage: "sun.max"),
            CommandPaletteItem(id: "dest:readLater", title: "Read Later", subtitle: "Saved stories", category: "Destination", systemImage: "bookmark"),
            CommandPaletteItem(id: "dest:all", title: "All Stories", subtitle: "Complete unread stream", category: "Destination", systemImage: "tray.full"),
            CommandPaletteItem(id: "action:triage", title: "Triage Mode", subtitle: "Swipe deck ranked by AI", category: "Action", systemImage: "rectangle.stack", shortcutHint: "⌘T", keywords: ["swipe", "inbox"]),
            CommandPaletteItem(id: "action:following", title: "Following", subtitle: "Tracked story timelines", category: "Action", systemImage: "pin", shortcutHint: "⇧⌘F", keywords: ["stories", "updates"]),
            CommandPaletteItem(id: "action:alerts", title: "Alerts", subtitle: "Semantic watch queries", category: "Action", systemImage: "bell", shortcutHint: "⇧⌘A", keywords: ["watch", "queries"]),
            CommandPaletteItem(id: "action:refresh", title: "Refresh All Feeds", subtitle: "Sync latest entries", category: "Action", systemImage: "arrow.clockwise", shortcutHint: "⌘R", keywords: ["sync", "reload"]),
            CommandPaletteItem(id: "action:markAllRead", title: "Mark All Read", subtitle: "Current view", category: "Action", systemImage: "checkmark.circle", shortcutHint: "⇧A", keywords: ["clear"]),
            CommandPaletteItem(id: "action:addFeed", title: "Add Feed…", subtitle: "RSS, YouTube, or topic", category: "Action", systemImage: "plus", shortcutHint: "⌘N", keywords: ["subscribe", "new"]),
            CommandPaletteItem(id: "action:organize", title: "Organize & OPML…", subtitle: "Folders and import/export", category: "Action", systemImage: "folder.badge.gearshape", shortcutHint: "⇧⌘O", keywords: ["opml", "folders"]),
            CommandPaletteItem(id: "action:settings", title: "Settings…", subtitle: "Appearance, sync, server", category: "Action", systemImage: "gearshape", shortcutHint: "⌘,", keywords: ["theme", "preferences"]),
            CommandPaletteItem(id: "toggle:unread", title: store.preferences.unreadOnly ? "Show All Articles" : "Show Unread Only", category: "Filter", systemImage: "line.3.horizontal.decrease.circle", keywords: ["filter", "read"]),
            CommandPaletteItem(id: "toggle:dedupe", title: store.preferences.dedupeEnabled ? "Turn Off Dedupe" : "Turn On Dedupe", category: "Filter", systemImage: "square.stack.3d.up", keywords: ["cluster", "duplicates"]),
            CommandPaletteItem(id: "view:titleOnly", title: "View: Title-Only", category: "Layout", systemImage: "list.bullet", shortcutHint: "⌘1"),
            CommandPaletteItem(id: "view:magazine", title: "View: Magazine", category: "Layout", systemImage: "rectangle.grid.1x2", shortcutHint: "⌘2"),
            CommandPaletteItem(id: "view:cards", title: "View: Cards", category: "Layout", systemImage: "rectangle.grid.2x2", shortcutHint: "⌘3"),
            CommandPaletteItem(id: "view:fullArticles", title: "View: Full Articles", category: "Layout", systemImage: "doc.richtext", shortcutHint: "⌘4"),
            CommandPaletteItem(id: "theme:dark", title: "Theme: Dark", category: "Appearance", systemImage: "moon.fill"),
            CommandPaletteItem(id: "theme:oled", title: "Theme: OLED Black", category: "Appearance", systemImage: "circle.fill"),
            CommandPaletteItem(id: "theme:light", title: "Theme: Light", category: "Appearance", systemImage: "sun.max.fill"),
            CommandPaletteItem(id: "theme:system", title: "Theme: System", category: "Appearance", systemImage: "circle.lefthalf.filled")
        ]

        for category in store.aggregatedTopicCategories {
            let unread = store.counters.unreadCount(forCategoryId: category.id, feeds: store.feeds)
            items.append(
                CommandPaletteItem(
                    id: "topic:\(category.id)",
                    title: category.title,
                    subtitle: unread > 0 ? "Topic · \(unread) unread" : "Topic",
                    category: "Topic",
                    systemImage: "rectangle.3.group"
                )
            )
        }

        for feed in store.feeds {
            let unread = store.counters.unreadCount(forFeedId: feed.id)
            let catTitle = feed.categoryTitle ?? ""
            items.append(
                CommandPaletteItem(
                    id: "feed:\(feed.id)",
                    title: feed.title,
                    subtitle: unread > 0 ? "\(unread) unread" : catTitle,
                    category: "Feed",
                    systemImage: "dot.radiowaves.up.forward",
                    keywords: catTitle.isEmpty ? [] : [catTitle]
                )
            )
        }
        return items
    }

    private var filteredItems: [CommandPaletteItem] {
        CommandPaletteMatcher.rank(query: query, items: allItems)
    }

    var body: some View {
        let results = filteredItems
        VStack(spacing: 0) {
            HStack(spacing: ClassicSpace.sm) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.accent)
                TextField("Jump to feed, view, or action…", text: $query)
                    .font(.system(size: 16))
                    .focused($isSearchFocused)
                    .noAutocapitalization()
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit {
                        guard results.indices.contains(selectedIndex) else { return }
                        run(results[selectedIndex])
                    }
                    .onChange(of: query) { _, _ in
                        selectedIndex = 0
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.metadata)
                            .classicHitSlop(minWidth: ClassicLayout.controlCompact, minHeight: ClassicLayout.controlCompact)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
                Button("Close") {
                    isPresented = false
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.metadata)
                .classicHitSlop(minWidth: 44, minHeight: 44)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, ClassicSpace.md)
            .padding(.vertical, ClassicSpace.xs)
            .background(palette.elevatedBackground)

            Divider().overlay(palette.hairline)

            if results.isEmpty {
                VStack(spacing: ClassicSpace.xs) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(palette.metadata)
                    Text("No matching commands or feeds")
                        .font(.subheadline)
                        .foregroundStyle(palette.metadata)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { idx, item in
                                row(item, isSelected: idx == selectedIndex)
                                    .id(item.id)
                                    .onTapGesture {
                                        run(item)
                                    }
                            }
                        }
                        .padding(ClassicSpace.xs)
                    }
                    .onChange(of: selectedIndex) { _, newIdx in
                        if results.indices.contains(newIdx) {
                            proxy.scrollTo(results[newIdx].id, anchor: .center)
                        }
                    }
                }
            }
        }
        .background(palette.background)
        .onKeyPress(.downArrow) {
            if !results.isEmpty {
                selectedIndex = min(results.count - 1, selectedIndex + 1)
            }
            return .handled
        }
        .onKeyPress(.upArrow) {
            if !results.isEmpty {
                selectedIndex = max(0, selectedIndex - 1)
            }
            return .handled
        }
        .onKeyPress(.escape) {
            isPresented = false
            return .handled
        }
        .onAppear {
            selectedIndex = 0
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                isSearchFocused = true
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #else
        .frame(width: 520, height: 420)
        #endif
    }

    private func row(_ item: CommandPaletteItem, isSelected: Bool) -> some View {
        HStack(spacing: ClassicSpace.sm) {
            Image(systemName: item.systemImage)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(isSelected ? palette.accent : palette.snippet)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 14.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(palette.titleUnread)
                    .lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: ClassicSpace.xs)
            if showShortcutHints, let hint = item.shortcutHint {
                Text(hint)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.badgeText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(palette.badgeBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Text(item.category)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(palette.metadata)
            }
        }
        .padding(.horizontal, ClassicSpace.sm)
        .padding(.vertical, 9)
        .frame(minHeight: ClassicLayout.controlCompact)
        .background(isSelected ? palette.drawerSelected : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
    }

    private func run(_ item: CommandPaletteItem) {
        let itemID = item.id
        Haptics.subtleSelection()
        onSelectCommand(itemID)
        isPresented = false
    }
}

@MainActor
enum CommandPaletteDispatcher {
    static func execute(_ itemID: String, on store: ScrollerStore) {
        if itemID.hasPrefix("feed:"), let fid = Int(itemID.dropFirst(5)),
           let feed = store.feeds.first(where: { $0.id == fid }) {
            store.selectDestination(.feed(id: feed.id, title: feed.title))
            return
        }
        if itemID.hasPrefix("topic:"), let cid = Int(itemID.dropFirst(6)),
           let cat = store.categories.first(where: { $0.id == cid }) {
            store.selectDestination(.category(id: cat.id, title: cat.title))
            return
        }
        switch itemID {
        case "dest:today": store.selectDestination(.today)
        case "dest:readLater": store.selectDestination(.readLater)
        case "dest:all": store.selectDestination(.all)
        case "action:triage": store.isShowingTriage = true
        case "action:following": store.isShowingFollowing = true
        case "action:alerts": store.isShowingAlerts = true
        case "action:refresh": Task { await store.syncAll(triggerServerRefresh: true) }
        case "action:markAllRead": store.requestMarkAllRead()
        case "action:addFeed": store.isShowingAddFeed = true
        case "action:organize": store.isShowingOrganize = true
        case "action:settings": store.isShowingSettings = true
        case "toggle:unread": store.preferences.unreadOnly.toggle()
        case "toggle:dedupe": store.preferences.dedupeEnabled.toggle()
        case "view:titleOnly": store.preferences.defaultView = .titleOnly
        case "view:magazine": store.preferences.defaultView = .magazine
        case "view:cards": store.preferences.defaultView = .cards
        case "view:fullArticles": store.preferences.defaultView = .fullArticles
        case "theme:dark": store.preferences.themeMode = .dark
        case "theme:oled": store.preferences.themeMode = .oledBlack
        case "theme:light": store.preferences.themeMode = .light
        case "theme:system": store.preferences.themeMode = .system
        default: break
        }
    }
}
