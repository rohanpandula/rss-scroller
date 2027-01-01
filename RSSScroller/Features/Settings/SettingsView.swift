import RSSScrollerCore
import SwiftUI

struct SettingsView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.duoLayout) private var metrics
    @Environment(\.dismiss) private var dismiss
    @State private var isShowingPairDevice = false
    @State private var isShowingXFeedTuning = false

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            ScrollViewReader { proxy in
            Form {
                Section("Server & Sync") {
                    HStack {
                        Text("Backend")
                        Spacer()
                        Text(store.isDemoMode ? "Offline Demo" : (store.accountConfig?.baseURLString ?? "Not connected"))
                            .foregroundStyle(palette.metadata)
                            .lineLimit(1)
                    }
                    if let last = store.lastSyncDate {
                        HStack {
                            Text("Last Synced")
                            Spacer()
                            Text(last, style: .relative)
                                .foregroundStyle(palette.metadata)
                        }
                    }
                    Button("Server Connection…") {
                        dismiss()
                        store.isShowingServerSetup = true
                    }
                    if store.hasAIConnection {
                        Button {
                            isShowingPairDevice = true
                        } label: {
                            Label("Pair Another Device (QR Code)…", systemImage: "qrcode")
                        }
                    }
                    Button("Disconnect & Clear Cache", role: .destructive) {
                        Task {
                            await store.disconnectServer()
                            dismiss()
                        }
                    }
                }

                Section("Intelligence") {
                    Toggle("Dedupe Stories Across Feeds", isOn: $store.preferences.dedupeEnabled)
                    Toggle("Hide Sponsored Posts & Ads", isOn: $store.preferences.hideSponsoredPosts)
                    Toggle("Hide YouTube Shorts", isOn: $store.preferences.hideYouTubeShorts)
                    HStack {
                        Text("Preference Sync")
                        Spacer()
                        Text(store.prefsSyncStatus)
                            .font(.caption)
                            .foregroundStyle(store.aiConnected ? palette.accent : palette.metadata)
                    }
                    HStack {
                        Text("Intelligence Server Status")
                        Spacer()
                        Text(store.aiConnected ? "Connected" : (store.hasAIConnection ? "Offline" : "Not configured"))
                            .foregroundStyle(store.aiConnected ? palette.accent : palette.metadata)
                    }
                    if !store.aiLastIndexedAt.isEmpty {
                        HStack {
                            Text("Last Indexed")
                            Spacer()
                            Text(store.aiLastIndexedAt)
                                .font(.caption)
                                .foregroundStyle(palette.metadata)
                        }
                    }
                    Button(store.isIndexing ? "Indexing…" : "Re-index Feeds Now") {
                        Task { await store.triggerAISyncNow() }
                    }
                    .disabled(!store.hasAIConnection || store.isIndexing)
                    if let message = store.indexMessage { Text(message).font(.footnote) }
                    Button("Enable Story & Alert Notifications") {
                        Task { await NotificationService.requestAuthorizationIfNeeded() }
                    }
                    if store.hasAIConnection {
                        Button {
                            isShowingXFeedTuning = true
                        } label: {
                            Label("Tune For You on X…", systemImage: "slider.horizontal.3")
                        }
                    }
                }

                Section("Classic Reading Behavior") {
                    Picker("Scroll Style", selection: $store.preferences.scrollMode) {
                        ForEach(ScrollMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    Picker("Start Page", selection: $store.preferences.startPage) {
                        ForEach(StartPageOption.allCases) { opt in
                            Text(opt.label).tag(opt)
                        }
                    }
                    Picker("Default View", selection: $store.preferences.defaultView) {
                        ForEach(FeedViewMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    Picker("Density", selection: $store.preferences.density) {
                        ForEach(ViewDensity.allCases) { density in
                            Text(density.label).tag(density)
                        }
                    }
                    Picker("Sort Order", selection: $store.preferences.sortOrder) {
                        ForEach(SortOrder.allCases) { order in
                            Text(order.label).tag(order)
                        }
                    }
                    Toggle("Unread Only", isOn: $store.preferences.unreadOnly)
                }

                Section("Mark as Read") {
                    Toggle("Auto-Mark Read on Page Flip", isOn: $store.preferences.autoMarkReadOnPageFlip)
                    Toggle("Auto-Mark Read on Scroll (Smooth)", isOn: $store.preferences.autoMarkReadOnScroll)
                    Toggle("Pull Up to Mark All as Read", isOn: $store.preferences.pullUpToMarkAllRead)
                    Toggle("Confirm Before Mark All Read", isOn: $store.preferences.confirmMarkAllRead)
                }

                Section("Swipe Gestures") {
                    Picker("Short Swipe Left", selection: $store.preferences.swipeLeftShort) {
                        ForEach(SwipeActionType.allCases) { action in
                            Text(action.label).tag(action)
                        }
                    }
                    Picker("Long Swipe Left", selection: $store.preferences.swipeLeftLong) {
                        ForEach(SwipeActionType.allCases) { action in
                            Text(action.label).tag(action)
                        }
                    }
                    Picker("Swipe Right", selection: $store.preferences.swipeRight) {
                        ForEach(SwipeActionType.allCases) { action in
                            Text(action.label).tag(action)
                        }
                    }
                }

                Section("Appearance & Typography") {
                    Picker("Theme", selection: $store.preferences.themeMode) {
                        ForEach(ClassicThemeMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    Picker("Font Family", selection: $store.preferences.fontFamily) {
                        ForEach(ReaderFontFamily.allCases) { family in
                            Text(family.label).tag(family)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Font Size: \(MagneticSliderMath.formattedPointSize(store.preferences.fontSize))")
                        EditorialMagneticSlider(
                            value: $store.preferences.fontSize,
                            range: 13...24,
                            step: 0.5,
                            milestones: [14, 16, 18, 20, 22],
                            label: "Font Size"
                        )
                    }
                    .padding(.vertical, 2)
                    .id("appearance")
                    Picker("Line Spacing", selection: $store.preferences.lineSpacing) {
                        ForEach(LineSpacingMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                }

                Section("Web & Full Text") {
                    Toggle("Open Websites in Safari Reader Mode", isOn: $store.preferences.safariReaderMode)
                    Toggle("Auto-Fetch Full Text for Short Snippets", isOn: $store.preferences.autoFetchFullTextWhenShort)
                }

                Section("Display Posture") {
                    HStack {
                        Text("Layout Mode")
                        Spacer()
                        Text(metrics.formFactor.displayName)
                            .foregroundStyle(palette.accent)
                            .fontWeight(.medium)
                    }
                    HStack {
                        Text("Viewport")
                        Spacer()
                        Text("\(Int(metrics.width)) × \(Int(metrics.height)) pt")
                            .monospacedDigit()
                            .foregroundStyle(palette.metadata)
                    }
                    HStack {
                        Text("Hinge Status")
                        Spacer()
                        Text(metrics.hingeStatus.displayName)
                            .foregroundStyle(palette.metadata)
                    }
                    if let angle = metrics.hingeAngleRadians {
                        HStack {
                            Text("Hinge Angle")
                            Spacer()
                            Text("\(Int((angle * 180 / .pi).rounded()))°")
                                .monospacedDigit()
                                .foregroundStyle(palette.metadata)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            #if DEBUG
            .onAppear {
                if ProcessInfo.processInfo.environment["RSS_AUDIT_SCREEN"] == "settings-appearance" {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(150))
                        withAnimation(nil) {
                            proxy.scrollTo("appearance", anchor: .center)
                        }
                    }
                }
            }
            #endif
            }
            .navigationTitle("Settings")
            .inlineNavigationBarTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $isShowingPairDevice) {
                PairDeviceSheet()
                    .environment(store)
                    .environment(\.classicPalette, palette)
                    .preferredColorScheme(palette.isDark ? .dark : .light)
            }
            .sheet(isPresented: $isShowingXFeedTuning) {
                XFeedTuningSheet()
                    .environment(store)
                    .environment(\.classicPalette, palette)
                    .preferredColorScheme(palette.isDark ? .dark : .light)
            }
        }
    }
}
