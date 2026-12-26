import RSSScrollerCore
import SwiftUI

private struct StarterFeedSuggestion: Identifiable {
    var id: String { url }
    let title: String
    let category: String
    let url: String
}

private enum AddFeedTab: String, CaseIterable, Identifiable {
    case urlOrYouTube = "URL / YouTube"
    case topic = "By Topic"
    case starters = "Starters"
    var id: String { rawValue }
}

struct AddFeedView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var tab: AddFeedTab = .urlOrYouTube
    @State private var inputURL: String = ""
    @State private var topicQuery: String = ""
    @State private var selectedCategoryId: Int = 0
    @State private var fetchFullText: Bool = false
    @State private var discovered: [DiscoveredFeed] = []
    @State private var topicRecs: [FeedRecommendation] = []
    @State private var isSearching = false
    @State private var isSubscribing = false
    @State private var statusMessage: String?

    private let starters: [StarterFeedSuggestion] = [
        .init(title: "Stratechery (Free)", category: "Tech", url: "https://stratechery.com/feed/"),
        .init(title: "MacStories", category: "Apple & iOS", url: "https://www.macstories.net/feed/"),
        .init(title: "Quanta Magazine", category: "Science", url: "https://api.quantamagazine.org/feed/"),
        .init(title: "Kottke.org", category: "Design", url: "https://feeds.kottke.org/main"),
        .init(title: "Casual Photophile", category: "Photography", url: "https://casualphotophile.com/feed/")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Mode", selection: $tab) {
                        ForEach(AddFeedTab.allCases) { t in
                            Text(t.rawValue).tag(t)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)

                    Picker("Category", selection: $selectedCategoryId) {
                        ForEach(store.categories) { cat in
                            Text(cat.title).tag(cat.id)
                        }
                    }
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(palette.accent)
                    }
                }

                switch tab {
                case .urlOrYouTube:
                    urlOrYouTubeSections
                case .topic:
                    topicSections
                case .starters:
                    startersSection
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Add Content")
            .inlineNavigationBarTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                selectedCategoryId = store.categories.first?.id ?? 0
                if let pending = store.pendingSubscribeURL, !pending.isEmpty {
                    inputURL = pending
                    tab = .urlOrYouTube
                    store.pendingSubscribeURL = nil
                }
            }
        }
    }

    @ViewBuilder
    private var urlOrYouTubeSections: some View {
        Section("Website, RSS, or YouTube") {
            TextField("Website or channel", text: $inputURL, prompt: Text("https://example.com or @MKBHD"))
                .labelsHidden()
                .urlTextInputBehavior()
                .autocorrectionDisabled()
            Toggle("Fetch Full Article Text", isOn: $fetchFullText)
            Button {
                discoverOrResolveYouTube()
            } label: {
                HStack {
                    if isSearching { ProgressView() }
                    Text(isSearching ? "Checking…" : (YouTubeURLParser.looksLikeYouTubeInput(inputURL) ? "Resolve YouTube Channel" : "Discover Feeds"))
                        .fontWeight(.semibold)
                }
            }
            .disabled(isSearching || inputURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }

        if !discovered.isEmpty {
            Section(discovered.first?.type == "Direct URL" ? "Confirm URL with Provider" : "Found Feeds") {
                ForEach(discovered) { feed in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(feed.title.isEmpty ? feed.url : feed.title)
                                .font(.subheadline.weight(.semibold))
                            Text(feed.url)
                                .font(.caption)
                                .foregroundStyle(palette.metadata)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Follow") { subscribe(url: feed.url) }
                            .buttonStyle(.borderedProminent)
                            .tint(palette.accent)
                            .disabled(isSubscribing)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var topicSections: some View {
        Section("Describe a Topic in Plain English") {
            TextField("", text: $topicQuery, prompt: Text("e.g. independent watchmaking, LA housing policy"))
                .labelsHidden()
            Button {
                searchByTopic()
            } label: {
                HStack {
                    if isSearching { ProgressView() }
                    Text(isSearching ? "Finding niche feeds…" : "Find Best Feeds")
                        .fontWeight(.semibold)
                }
            }
            .disabled(isSearching || topicQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }

        if !topicRecs.isEmpty {
            Section("Verified Blogs & Newsletters") {
                ForEach(topicRecs) { rec in
                    let already = store.feeds.contains { $0.feedURL == rec.feedURL }
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(rec.title).font(.subheadline.weight(.semibold))
                            Text(rec.reason).font(.caption).foregroundStyle(palette.snippet)
                        }
                        Spacer()
                        if already {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.accent)
                        } else {
                            Button("Follow") { subscribe(url: rec.feedURL) }
                                .buttonStyle(.bordered)
                                .tint(palette.accent)
                        }
                    }
                }
            }
        }
    }

    private var startersSection: some View {
        Section("Curated Suggestions") {
            ForEach(starters) { item in
                let already = store.feeds.contains { $0.feedURL == item.url }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.subheadline.weight(.medium))
                        Text(item.category).font(.caption).foregroundStyle(palette.metadata)
                    }
                    Spacer()
                    if already {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.accent)
                    } else {
                        Button("Follow") { subscribe(url: item.url) }
                            .buttonStyle(.bordered)
                            .tint(palette.accent)
                            .disabled(isSubscribing)
                    }
                }
            }
        }
    }

    private func discoverOrResolveYouTube() {
        let trimmed = inputURL.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearching = true
        statusMessage = nil
        discovered = []
        Task {
            defer { isSearching = false }
            do {
                if YouTubeURLParser.looksLikeYouTubeInput(trimmed) {
                    let yt = try await store.resolveYouTube(input: trimmed)
                    discovered = [DiscoveredFeed(url: yt.feedURL, title: "YouTube: \(yt.title)", type: "atom")]
                    statusMessage = "Resolved YouTube channel! Tap Follow to subscribe."
                } else {
                    var raw = trimmed
                    if !raw.contains("://") { raw = "https://" + raw }
                    let found = try await store.discoverFeeds(url: raw)
                    discovered = found
                    if found.isEmpty { statusMessage = "No feeds found at that address." }
                }
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func searchByTopic() {
        let trimmed = topicQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearching = true
        statusMessage = nil
        topicRecs = []
        Task {
            defer { isSearching = false }
            do {
                let recs = try await store.discoverFeedsByTopic(trimmed)
                topicRecs = recs
                if recs.isEmpty { statusMessage = "No live RSS feeds verified for that topic." }
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }

    private func subscribe(url: String) {
        let catId = selectedCategoryId == 0 ? (store.categories.first?.id ?? 1) : selectedCategoryId
        isSubscribing = true
        statusMessage = nil
        Task {
            defer { isSubscribing = false }
            do {
                try await store.subscribe(feedURL: url, categoryId: catId, crawler: fetchFullText)
                statusMessage = "Subscribed successfully!"
                Haptics.markAllSuccess()
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }
}
