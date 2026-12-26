import RSSScrollerCore
import SwiftUI

struct WatchQueriesView: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var newQueryText = ""
    @State private var newSensitivity: WatchSensitivity = .balanced
    @State private var newIncludeWeb = false
    @State private var isEvaluating = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let error = store.activityError {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                Section("New Semantic Alert") {
                    TextField("e.g. Mercedes MB.DRIVE ASSIST PRO pricing", text: $newQueryText)
                    Picker("Sensitivity", selection: $newSensitivity) {
                        ForEach(WatchSensitivity.allCases) { s in
                            Text(s.label).tag(s)
                        }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Also monitor web news", isOn: $newIncludeWeb)
                    Button {
                        createQuery()
                    } label: {
                        Text("Create Watch Query")
                            .fontWeight(.semibold)
                            .foregroundStyle(palette.accent)
                    }
                    .disabled(newQueryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let errorMessage {
                        Text(errorMessage).font(.caption).foregroundStyle(.red)
                    }
                }

                if !store.watchQueries.isEmpty {
                    Section("Active Alerts") {
                        ForEach(store.watchQueries) { q in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(q.queryText)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(q.muted ? palette.metadata : palette.titleUnread)
                                    Spacer()
                                    if q.muted {
                                        Text("MUTED")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(palette.metadata)
                                    }
                                }
                                HStack(spacing: 12) {
                                    Menu {
                                        ForEach(WatchSensitivity.allCases) { s in
                                            Button(s.label) {
                                                Task { await store.updateWatchQuery(id: q.id, sensitivity: s) }
                                            }
                                        }
                                    } label: {
                                        Label(q.sensitivity.label, systemImage: "slider.horizontal.3")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(palette.accent)
                                    }
                                    Button(q.muted ? "Unmute" : "Mute") {
                                        Task { await store.updateWatchQuery(id: q.id, muted: !q.muted) }
                                    }
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.snippet)
                                    .buttonStyle(.borderless)
                                    Spacer()
                                    Text("\(q.hitCount) \(q.hitCount == 1 ? "hit" : "hits")")
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(palette.metadata)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task { await store.deleteWatchQuery(id: q.id) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                Section("Recent Matches") {
                    if store.watchHits.isEmpty {
                        Text("No semantic matches yet. Alerts notify only when articles truly match your intent.")
                            .font(.caption)
                            .foregroundStyle(palette.metadata)
                    } else {
                        ForEach(store.watchHits) { hit in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(hit.articleTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.titleUnread)
                                Text(hit.reasonOneLine)
                                    .font(.caption)
                                    .foregroundStyle(palette.accent)
                                HStack {
                                    Text(hit.sourceTitle)
                                        .font(.caption2)
                                        .foregroundStyle(palette.metadata)
                                    Spacer()
                                    Button("Good") {
                                        Task { await store.sendWatchHitFeedback(hitId: hit.id, good: true) }
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                    .buttonStyle(.borderless)
                                    Button("Not a match") {
                                        Task { await store.sendWatchHitFeedback(hitId: hit.id, good: false) }
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.metadata)
                                    .buttonStyle(.borderless)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if let aid = hit.articleId, store.allCachedEntriesByID[aid] != nil {
                                    dismiss()
                                    store.openArticleByID(aid)
                                } else if let url = URL(string: hit.articleURL) {
                                    dismiss()
                                    store.directBrowserURL = url
                                }
                            }
                        }
                    }
                }
            }
            .onDisappear { store.activityError = nil }
            .navigationTitle("Alerts")
            .inlineNavigationBarTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .trailingAdaptive) {
                    Button {
                        isEvaluating = true
                        Task {
                            await store.evaluateWatchQueriesNow()
                            isEvaluating = false
                        }
                    } label: {
                        if isEvaluating { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(isEvaluating)
                    .accessibilityLabel("Evaluate alerts now")
                }
            }
        }
    }

    private func createQuery() {
        let trimmed = newQueryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        errorMessage = nil
        Task {
            do {
                try await store.createWatchQuery(text: trimmed, sensitivity: newSensitivity, includeWeb: newIncludeWeb)
                newQueryText = ""
                Haptics.markAllSuccess()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
