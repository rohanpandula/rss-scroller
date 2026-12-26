import RSSScrollerCore
import SwiftUI
import UniformTypeIdentifiers

struct OrganizeFeedsView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var newCategoryTitle = ""
    @State private var isImportingOPML = false
    @State private var exportedOPMLURL: URL?
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(palette.accent)
                    }
                }

                Section("OPML Backup & Import") {
                    Button {
                        isImportingOPML = true
                    } label: {
                        Label("Import OPML File", systemImage: "square.and.arrow.down")
                    }

                    Button {
                        exportOPML()
                    } label: {
                        Label("Export OPML File", systemImage: "square.and.arrow.up")
                    }

                    if let exportedOPMLURL {
                        ShareLink(item: exportedOPMLURL) {
                            Label("Share Exported OPML", systemImage: "doc.badge.arrow.up")
                                .foregroundStyle(palette.accent)
                        }
                    }
                }

                Section("New Category") {
                    HStack {
                        TextField("Category name", text: $newCategoryTitle)
                        Button("Create") {
                            let title = newCategoryTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !title.isEmpty else { return }
                            newCategoryTitle = ""
                            Task {
                                do {
                                    _ = try await store.createCategory(title: title)
                                    statusMessage = "Created category '\(title)'."
                                } catch {
                                    statusMessage = error.localizedDescription
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(newCategoryTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                ForEach(store.categories) { category in
                    Section {
                        let catFeeds = store.feeds(in: category.id)
                        ForEach(catFeeds) { feed in
                            HStack {
                                FeedFaviconView(feedId: feed.id, fallbackTitle: feed.title, size: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(feed.title)
                                        .font(.subheadline.weight(.medium))
                                    Text(feed.crawler ? "Full-text crawler on" : feed.feedURL)
                                        .font(.caption)
                                        .foregroundStyle(palette.metadata)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { feed.crawler },
                                    set: { newVal in
                                        applyChange { try await store.updateFeed(id: feed.id, title: nil, categoryId: nil, crawler: newVal) }
                                    }
                                ))
                                .labelsHidden()
                                .tint(palette.accent)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    applyChange { try await store.deleteFeed(id: feed.id) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        let isTopic = store.isAggregatedTopic(category.id)
                        HStack(spacing: 8) {
                            Text(category.title)
                            Spacer()
                            Button {
                                store.toggleAggregatedTopic(category.id)
                            } label: {
                                Text(isTopic ? "Topic ✓" : "Group as Topic")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(isTopic ? .white : palette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(isTopic ? palette.accent : palette.accentSoft, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            if store.feeds(in: category.id).isEmpty {
                                Button("Remove") {
                                    applyChange { try await store.deleteCategory(id: category.id) }
                                }
                                .font(.caption)
                                .foregroundStyle(.red)
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Organize Feeds")
            .inlineNavigationBarTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $isImportingOPML,
                allowedContentTypes: [.xml, UTType(filenameExtension: "opml") ?? .xml]
            ) { result in
                handleImport(result)
            }
        }
    }

    private func applyChange(_ operation: @escaping @MainActor () async throws -> Void) {
        statusMessage = nil
        Task {
            do { try await operation() }
            catch { statusMessage = error.localizedDescription }
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                statusMessage = "Could not read selected file."
                return
            }
            Task {
                do {
                    try await store.importOPML(data: data)
                    statusMessage = "Imported OPML successfully!"
                    Haptics.markAllSuccess()
                } catch {
                    statusMessage = error.localizedDescription
                }
            }
        case .failure(let error):
            statusMessage = error.localizedDescription
        }
    }

    private func exportOPML() {
        Task {
            do {
                let xml = try await store.exportOPML()
                let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("rss-scroller-subscriptions.opml")
                try Data(xml.utf8).write(to: fileURL, options: .atomic)
                exportedOPMLURL = fileURL
                statusMessage = "OPML ready to share below."
            } catch {
                statusMessage = error.localizedDescription
            }
        }
    }
}
