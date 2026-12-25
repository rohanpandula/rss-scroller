import FeedlyClassicCore
import SwiftUI

struct SimilarFeedsSheet: View {
    let sourceFeed: RSSFeed

    @Environment(FeedlyStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var recs: [FeedRecommendation] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var subscribedURLs: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        FeedFaviconView(feedId: sourceFeed.id, fallbackTitle: sourceFeed.title, size: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Similar to \(sourceFeed.title)")
                                .font(.headline)
                                .foregroundStyle(palette.titleUnread)
                            Text("Verified indie blogs, newsletters, and niche sources")
                                .font(.caption)
                                .foregroundStyle(palette.metadata)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if isLoading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView().tint(palette.accent)
                            Text("Finding and verifying live RSS feeds…")
                                .font(.subheadline)
                                .foregroundStyle(palette.metadata)
                        }
                        .padding(.vertical, 12)
                    }
                } else if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red).font(.footnote)
                    }
                } else if recs.isEmpty {
                    Section {
                        Text("No verified similar feeds found right now. Try topic discovery in Add Content.")
                            .font(.subheadline)
                            .foregroundStyle(palette.metadata)
                    }
                } else {
                    Section("Recommendations") {
                        ForEach(recs) { rec in
                            let already = subscribedURLs.contains(rec.feedURL) || store.feeds.contains { $0.feedURL == rec.feedURL }
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(rec.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(palette.titleUnread)
                                    Text(rec.reason)
                                        .font(.caption)
                                        .foregroundStyle(palette.snippet)
                                    Text(rec.feedURL)
                                        .font(.caption2)
                                        .foregroundStyle(palette.metadata)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if already {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(palette.accent)
                                        .padding(.top, 4)
                                } else {
                                    Button("Follow") {
                                        subscribe(rec)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(palette.accent)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("Feeds Like This")
            .inlineNavigationBarTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await load()
            }
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            recs = try await store.fetchSimilarFeeds(for: sourceFeed)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func subscribe(_ rec: FeedRecommendation) {
        let catId = sourceFeed.categoryId == 0 ? (store.categories.first?.id ?? 1) : sourceFeed.categoryId
        Task {
            do {
                try await store.subscribe(feedURL: rec.feedURL, categoryId: catId)
                subscribedURLs.insert(rec.feedURL)
                Haptics.markAllSuccess()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
