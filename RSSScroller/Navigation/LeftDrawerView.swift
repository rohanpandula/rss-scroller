import RSSScrollerCore
import SwiftUI

struct LeftDrawerView: View {
    let isSidebarMode: Bool

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(palette.hairline)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    smartSection

                    if !store.aggregatedTopicCategories.isEmpty {
                        HStack {
                            Text("TOPICS")
                                .font(.system(size: 11, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(palette.metadata)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 18)
                        .padding(.bottom, 6)

                        ForEach(store.aggregatedTopicCategories) { category in
                            categoryGroup(category)
                        }
                    }

                    HStack {
                        Text("NEWS SOURCES")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(palette.metadata)
                        Spacer()
                        Button {
                            if !isSidebarMode { store.isDrawerOpen = false }
                            store.isShowingAddFeed = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.accent)
                                .classicHitSlop(minWidth: ClassicLayout.controlCompact, minHeight: ClassicLayout.controlCompact, alignment: .trailing)
                        }
                        .padding(.vertical, -10)
                        .accessibilityLabel("Add feed")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, store.aggregatedTopicCategories.isEmpty ? 18 : 14)
                    .padding(.bottom, 6)

                    ForEach(store.topLevelNewsSourceFeeds) { feed in
                        feedRow(feed, indented: false)
                    }

                    if store.feeds.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("No feeds yet")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.titleUnread)
                            Button {
                                if !isSidebarMode { store.isDrawerOpen = false }
                                store.isShowingAddFeed = true
                            } label: {
                                Label("Add your first feed", systemImage: "plus.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
                .padding(.vertical, 10)
            }

            Divider().overlay(palette.hairline)
            footer
        }
        .background(palette.drawerBackground)
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(palette.accent)
                    .frame(width: 28, height: 28)
                Image(systemName: "chevron.up")
                    .font(.system(size: 12, weight: .black))
                    .foregroundStyle(.white)
                    .offset(y: -3)
                Image(systemName: "chevron.up")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(.white.opacity(0.92))
                    .offset(y: 4)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("RSS Scroller")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(palette.titleUnread)
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 6, height: 6)
                    Text(statusSubtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.metadata)
                        .lineLimit(1)
                }
            }
            Spacer()
            if !metrics.isCompactWidth {
                Button {
                    NotificationCenter.default.post(name: .rssScrollerOpenCommandPalette, object: nil)
                } label: {
                    Text("⌘K")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.metadata)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.75)
                        }
                        .classicHitSlop(minWidth: ClassicLayout.controlCompact, minHeight: ClassicLayout.controlCompact)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open quick jump command palette")
            }

            Button {
                if !isSidebarMode { store.isDrawerOpen = false }
                store.isSearchActive = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.snippet)
                    .classicHitSlop(minWidth: ClassicLayout.controlCompact, minHeight: ClassicLayout.controlCompact)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search articles")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var smartSection: some View {
        VStack(spacing: 1) {
            drawerRow(
                title: "Today",
                systemImage: "sun.max",
                count: store.unreadCount(for: .today),
                destination: .today
            )
            drawerRow(
                title: "Read Later",
                systemImage: "bookmark",
                count: store.savedCount,
                destination: .readLater
            )
            drawerRow(
                title: "All",
                systemImage: "tray.full",
                count: store.counters.totalUnread,
                destination: .all
            )

            // Quiet intelligence shortcuts (invisible until useful)
            actionDrawerRow(
                title: "Triage",
                systemImage: "rectangle.stack",
                count: store.triageMustReadCount
            ) {
                if !isSidebarMode { store.isDrawerOpen = false }
                store.isShowingTriage = true
            }
            actionDrawerRow(
                title: "Following",
                systemImage: "pin",
                count: store.unreadStoryUpdatesCount
            ) {
                if !isSidebarMode { store.isDrawerOpen = false }
                store.isShowingFollowing = true
            }
            actionDrawerRow(
                title: "Alerts",
                systemImage: "bell",
                count: store.unreadWatchHitsCount
            ) {
                if !isSidebarMode { store.isDrawerOpen = false }
                store.isShowingAlerts = true
            }
        }
    }

    private func actionDrawerRow(title: String, systemImage: String, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 14.5, weight: .regular))
                    .foregroundStyle(palette.snippet)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(palette.snippet)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(palette.metadata)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func categoryGroup(_ category: RSSCategory) -> some View {
        let catFeeds = store.feeds(in: category.id)
        let catUnread = store.counters.unreadCount(forCategoryId: category.id, feeds: store.feeds)
        let isCollapsed = store.collapsedCategoryIDs.contains(category.id)
        let dest = StreamDestination.category(id: category.id, title: category.title)
        let isSelected = store.currentDestination == dest

        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        store.toggleCategoryCollapsed(category.id)
                    }
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.metadata)
                        .classicHitSlop(minWidth: 36, minHeight: ClassicLayout.controlCompact)
                }
                .accessibilityLabel(isCollapsed ? "Expand \(category.title)" : "Collapse \(category.title)")

                Button {
                    store.selectDestination(dest)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "rectangle.3.group")
                            .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? palette.accent : palette.snippet)
                        Text(category.title)
                            .font(.system(size: 14.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? palette.titleUnread : palette.snippet)
                            .lineLimit(1)
                        Spacer()
                        if catUnread > 0 {
                            Text("\(catUnread)")
                                .font(.system(size: 12, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? palette.accent : palette.metadata)
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.trailing, 16)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 8)
            .background(isSelected ? palette.drawerSelected : Color.clear)
            .overlay(alignment: .leading) {
                if isSelected {
                    Rectangle().fill(palette.accent).frame(width: 3)
                }
            }
            .contextMenu {
                Button {
                    store.selectDestination(dest)
                    store.requestMarkAllRead()
                } label: {
                    Label("Mark Topic Read", systemImage: "checkmark.circle")
                }
                Button {
                    store.toggleAggregatedTopic(category.id)
                } label: {
                    Label("Ungroup into News Sources", systemImage: "rectangle.stack.badge.minus")
                }
                Button {
                    if !isSidebarMode { store.isDrawerOpen = false }
                    store.isShowingOrganize = true
                } label: {
                    Label("Organize Feeds", systemImage: "folder.badge.gearshape")
                }
            }

            if !isCollapsed {
                ForEach(catFeeds) { feed in
                    feedRow(feed, indented: true)
                }
            }
        }
    }

    private func feedRow(_ feed: RSSFeed, indented: Bool = true) -> some View {
        let dest = StreamDestination.feed(id: feed.id, title: feed.title)
        let isSelected = store.currentDestination == dest
        let unread = store.counters.unreadCount(forFeedId: feed.id)

        return Button {
            store.selectDestination(dest)
        } label: {
            HStack(spacing: 10) {
                FeedFaviconView(feedId: feed.id, fallbackTitle: feed.title, size: 17)
                Text(feed.title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : (unread > 0 ? .medium : .regular)))
                    .foregroundStyle(isSelected ? palette.titleUnread : (unread > 0 ? palette.titleUnread.opacity(0.88) : palette.metadata))
                    .lineLimit(1)
                Spacer()
                if unread > 0 {
                    Text("\(unread)")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? palette.accent : palette.metadata)
                }
            }
            .padding(.leading, indented ? 40 : 16)
            .padding(.trailing, 16)
            .padding(.vertical, 7)
            .background(isSelected ? palette.drawerSelected : Color.clear)
            .overlay(alignment: .leading) {
                if isSelected {
                    Rectangle().fill(palette.accent).frame(width: 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                store.selectDestination(dest)
                store.requestMarkAllRead()
            } label: {
                Label("Mark Feed Read", systemImage: "checkmark")
            }
            if !store.isAggregatedTopic(feed.categoryId),
               let cat = store.categories.first(where: { $0.id == feed.categoryId }),
               store.feeds(in: cat.id).count >= 2 {
                Button {
                    store.toggleAggregatedTopic(cat.id)
                } label: {
                    Label("Group ‘\(cat.title)’ as Topic", systemImage: "rectangle.3.group")
                }
            }
            if store.isXFeed(feed.id) {
                Button {
                    if !isSidebarMode { store.isDrawerOpen = false }
                    store.isShowingXFeedTuning = true
                } label: {
                    Label("Tune For You on X…", systemImage: "slider.horizontal.3")
                }
            }
            Button {
                if !isSidebarMode { store.isDrawerOpen = false }
                store.similarFeedsTarget = feed
            } label: {
                Label("Feeds Like This", systemImage: "safari.fill")
            }
            Button {
                if store.preferences.perFeedDirectBrowser.contains(feed.id) {
                    store.preferences.perFeedDirectBrowser.remove(feed.id)
                } else {
                    store.preferences.perFeedDirectBrowser.insert(feed.id)
                }
            } label: {
                let on = store.preferences.perFeedDirectBrowser.contains(feed.id)
                Label(on ? "Open in Native Reader" : "Open Website Directly", systemImage: "safari")
            }
            Button(role: .destructive) {
                Task { try? await store.deleteFeed(id: feed.id) }
            } label: {
                Label("Unsubscribe", systemImage: "trash")
            }
        }
    }

    private func drawerRow(title: String, systemImage: String, count: Int, destination: StreamDestination) -> some View {
        let isSelected = store.currentDestination == destination
        return Button {
            store.selectDestination(destination)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? palette.accent : palette.snippet)
                    .frame(width: 22)
                Text(title)
                    .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? palette.titleUnread : palette.snippet)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? palette.accent : palette.metadata)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(isSelected ? palette.drawerSelected : Color.clear)
            .overlay(alignment: .leading) {
                if isSelected {
                    Rectangle().fill(palette.accent).frame(width: 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button {
                cycleTheme()
            } label: {
                Label(store.preferences.themeMode.label, systemImage: themeIcon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.snippet)
                    .padding(.horizontal, ClassicSpace.xs)
                    .frame(minHeight: ClassicLayout.controlCompact)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cycle theme")

            Spacer()

            Button {
                if !isSidebarMode { store.isDrawerOpen = false }
                store.isShowingOrganize = true
            } label: {
                Image(systemName: "folder.badge.gearshape")
                    .font(.system(size: 15))
                    .foregroundStyle(palette.snippet)
                    .classicHitSlop(minWidth: ClassicLayout.controlCompact, minHeight: ClassicLayout.controlCompact)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Organize feeds and OPML")

            Button {
                if !isSidebarMode { store.isDrawerOpen = false }
                store.isShowingSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15))
                    .foregroundStyle(palette.snippet)
                    .classicHitSlop(minWidth: ClassicLayout.controlCompact, minHeight: ClassicLayout.controlCompact)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
    }

    private var statusColor: Color {
        if store.isDemoMode { return .orange }
        return store.isConnected ? palette.accent : .red
    }

    private var statusSubtitle: String {
        if store.isDemoMode { return "Demo Mode" }
        if store.isSyncing { return "Syncing…" }
        if !store.isConnected { return "Offline (\(store.pendingMutationCount) queued)" }
        return store.accountConfig?.normalizedBaseURL?.host(percentEncoded: false) ?? "Miniflux"
    }

    private var themeIcon: String {
        switch store.preferences.themeMode {
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        case .oledBlack: "circle.fill"
        case .system: "circle.lefthalf.filled"
        }
    }

    private func cycleTheme() {
        let all = ClassicThemeMode.allCases
        if let idx = all.firstIndex(of: store.preferences.themeMode) {
            store.preferences.themeMode = all[(idx + 1) % all.count]
        }
        Haptics.subtleSelection()
    }
}
