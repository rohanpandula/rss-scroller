import RSSScrollerCore
import SwiftUI

struct FollowedStoriesView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var isChecking = false
    @State private var collapsedStoryIDs: Set<Int> = []

    var body: some View {
        NavigationStack {
            List {
                if let error = store.activityError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                if store.followedStories.isEmpty {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "pin.circle")
                                .font(.system(size: 40))
                                .foregroundStyle(palette.metadata.opacity(0.6))
                            Text("No followed stories yet")
                                .font(.headline)
                                .foregroundStyle(palette.titleUnread)
                            Text("Tap the follow icon inside any article to track material developments across your feeds and the web.")
                                .font(.subheadline)
                                .foregroundStyle(palette.snippet)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    }
                } else {
                    ForEach(store.followedStories) { story in
                        storySection(story)
                    }
                }
            }
            .onDisappear { store.activityError = nil }
            .navigationTitle("Following")
            .inlineNavigationBarTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .trailingAdaptive) {
                    Button {
                        isChecking = true
                        Task {
                            await store.checkFollowedStoriesNow()
                            isChecking = false
                        }
                    } label: {
                        if isChecking { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(isChecking)
                    .accessibilityLabel("Check for story updates")
                }
            }
        }
    }

    private func storySection(_ story: FollowedStory) -> some View {
        let isExpanded = !collapsedStoryIDs.contains(story.id)
        return Section {
            Button {
                withAnimation {
                    if collapsedStoryIDs.contains(story.id) {
                        collapsedStoryIDs.remove(story.id)
                    } else {
                        collapsedStoryIDs.insert(story.id)
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(story.title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(palette.titleUnread)
                        Spacer()
                        if story.unreadCount > 0 {
                            Text("\(story.unreadCount)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(palette.accent, in: Capsule())
                        }
                    }
                    HStack(spacing: 8) {
                        Text(story.trackWeb ? "Feeds + Web" : "Feeds only")
                            .font(.caption)
                            .foregroundStyle(palette.metadata)
                        Text("· \(story.updates.count) update\(story.updates.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(palette.metadata)
                    }
                }
            }
            .swipeActions(edge: .trailing) {
                Button(role: .destructive) {
                    Task { await store.unfollowStory(id: story.id) }
                } label: {
                    Label("Unfollow", systemImage: "pin.slash")
                }
            }

            if isExpanded {
                if story.updates.isEmpty {
                    Text("No material changes since you started following.")
                        .font(.caption)
                        .foregroundStyle(palette.metadata)
                } else {
                    ForEach(story.updates) { update in
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(update.isRead ? palette.hairline : palette.accent)
                                .frame(width: 7, height: 7)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(update.summaryOneLine)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.titleUnread)
                                HStack {
                                    Text(update.sourceTitle)
                                        .font(.caption)
                                        .foregroundStyle(palette.metadata)
                                    Spacer()
                                    Button("Not material") {
                                        Task { await store.markStoryUpdateFeedback(updateId: update.id, notMaterial: true) }
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.metadata)
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if let aid = update.articleId, store.allCachedEntriesByID[aid] != nil {
                                dismiss()
                                store.openArticleByID(aid)
                            } else if let url = URL(string: update.articleURL) {
                                dismiss()
                                store.directBrowserURL = url
                            }
                        }
                    }
                }
            }
        }
    }
}
