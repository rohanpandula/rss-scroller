import RSSScrollerCore
import SwiftUI

struct SourceDeepDiveSheet: View {
    let entry: RSSEntry

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var feedbackMessage: String?

    private var sourceFeed: RSSFeed? {
        store.feeds.first(where: { $0.id == entry.feedId })
    }

    private var activeCluster: StoryCluster? {
        store.cluster(containing: entry.id)
    }

    private var moreFromSource: [RSSEntry] {
        store.allCachedEntriesByID.values
            .filter { $0.feedId == entry.feedId && $0.id != entry.id }
            .sorted { $0.publishedAt > $1.publishedAt }
            .prefix(6)
            .map { $0 }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            FeedFaviconView(feedId: entry.feedId, fallbackTitle: entry.sourceTitle, size: 18)
                            Text(entry.sourceTitle.uppercased())
                                .font(.system(size: 11, weight: .bold))
                                .tracking(0.6)
                                .foregroundStyle(palette.accent)
                            Spacer()
                            Text(entry.relativeAgeString())
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(palette.metadata)
                        }

                        Text(entry.title)
                            .font(.headline)
                            .foregroundStyle(palette.titleUnread)

                        if !entry.snippet.isEmpty {
                            Text(entry.snippet)
                                .font(.subheadline)
                                .foregroundStyle(palette.snippet)
                                .lineLimit(3)
                        }

                        Button {
                            dismiss()
                            store.openArticle(entry, within: [entry] + moreFromSource)
                        } label: {
                            Label("Read Story", systemImage: "book.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(palette.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                    .padding(.vertical, 4)
                }

                if let cluster = activeCluster {
                    let members = store.clusterMembers(for: cluster)
                    Section("Clustered Coverage (\(cluster.memberIds.count) sources)") {
                        if !cluster.divergenceNote.isEmpty {
                            Label(cluster.divergenceNote, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Color(hex: 0xE5A032))
                        }
                        ForEach(members) { member in
                            HStack(spacing: 10) {
                                FeedFaviconView(feedId: member.feedId, fallbackTitle: member.sourceTitle, size: 16)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(member.sourceTitle)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(member.id == entry.id ? palette.accent : palette.metadata)
                                    Text(member.title)
                                        .font(.subheadline)
                                        .foregroundStyle(palette.titleUnread)
                                        .lineLimit(2)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    dismiss()
                                    store.openArticle(member, within: members)
                                }
                                Spacer()
                                if member.id != cluster.primaryArticleId {
                                    Button("Split") {
                                        store.splitFromCluster(cluster: cluster, articleId: member.id)
                                    }
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                }

                Section("More from \(entry.sourceTitle)") {
                    if moreFromSource.isEmpty {
                        Text("No other cached stories from this source yet.")
                            .font(.subheadline)
                            .foregroundStyle(palette.metadata)
                    } else {
                        ForEach(moreFromSource) { item in
                            Button {
                                dismiss()
                                store.openArticle(item, within: moreFromSource)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.subheadline.weight(item.isUnread ? .semibold : .regular))
                                        .foregroundStyle(item.isUnread ? palette.titleUnread : palette.titleRead)
                                        .lineLimit(2)
                                    HStack(spacing: 6) {
                                        Text(item.relativeAgeString())
                                            .font(.caption)
                                            .monospacedDigit()
                                            .foregroundStyle(palette.metadata)
                                        if let score = store.triageScores[item.id] {
                                            Text("· \(score.bucket.label)")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(score.bucket == .mustRead ? palette.accent : palette.metadata)
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        dismiss()
                        store.activeReaderEntryID = nil
                        store.selectDestination(.feed(id: entry.feedId, title: entry.sourceTitle))
                    } label: {
                        Label("Open Full \(entry.sourceTitle) Feed", systemImage: "arrow.right.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }

                Section("Tune & Discover") {
                    HStack(spacing: 10) {
                        Button {
                            store.overrideTriage(entryId: entry.id, bucket: .mustRead)
                            feedbackMessage = "Boosted similar stories"
                        } label: {
                            Label("More Like This", systemImage: "hand.thumbsup.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(palette.accent)

                        Button {
                            store.overrideTriage(entryId: entry.id, bucket: .skip)
                            feedbackMessage = "Showing fewer like this"
                        } label: {
                            Label("Less Like This", systemImage: "hand.thumbsdown.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                    }

                    if let feedbackMessage {
                        Text(feedbackMessage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }

                    Button {
                        Task {
                            do {
                                try await store.followStory(from: entry, trackWeb: true)
                                feedbackMessage = "Following story updates"
                            } catch {
                                feedbackMessage = error.localizedDescription
                            }
                        }
                    } label: {
                        Label("Follow This Story", systemImage: "pin")
                    }

                    if let feed = sourceFeed {
                        Button {
                            let wasReading = store.activeReaderEntryID != nil
                            dismiss()
                            store.activeReaderEntryID = nil
                            if wasReading {
                                Task {
                                    try? await Task.sleep(for: .milliseconds(250))
                                    store.similarFeedsTarget = feed
                                }
                            } else {
                                store.similarFeedsTarget = feed
                            }
                        } label: {
                            Label("Feeds Like \(entry.sourceTitle)", systemImage: "safari.fill")
                        }
                    }

                    if store.isXFeed(entry.feedId) {
                        Button {
                            let wasReading = store.activeReaderEntryID != nil
                            dismiss()
                            store.activeReaderEntryID = nil
                            if wasReading {
                                Task {
                                    try? await Task.sleep(for: .milliseconds(250))
                                    store.isShowingXFeedTuning = true
                                }
                            } else {
                                store.isShowingXFeedTuning = true
                            }
                        } label: {
                            Label("Tune For You on X…", systemImage: "slider.horizontal.3")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(palette.background)
            .navigationTitle("Source Deep Dive")
            .inlineNavigationBarTitle()
            .presentationDragIndicator(.visible)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
