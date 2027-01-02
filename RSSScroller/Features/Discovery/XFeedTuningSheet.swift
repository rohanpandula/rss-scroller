import RSSScrollerCore
import SwiftUI

struct XFeedTuningSheet: View {
    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var config = XFeedConfig()
    @State private var learned: XLearnedState?
    @State private var newHandle = ""
    @State private var isLoading = false
    @State private var isSaving = false
    @State private var isRefreshing = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private let refreshOptions = [15, 30, 60, 120, 240, 360]

    var body: some View {
        NavigationStack {
            Form {
                if let statusMessage {
                    Section {
                        Label(statusMessage, systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.accent)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }

                Section("Learned by AI") {
                    if let learned {
                        if !learned.promotedHandles.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("PROMOTED HANDLES")
                                    .font(.caption2.weight(.bold))
                                    .tracking(0.6)
                                    .foregroundStyle(palette.accent)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(learned.promotedHandles, id: \.self) { handle in
                                            let affinity = learned.handleAffinity[handle]
                                            Text(affinity != nil ? "@\(handle) +\(String(format: "%.1f", affinity!))" : "@\(handle)")
                                                .font(.caption.weight(.semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(palette.accent)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(palette.accentSoft, in: Capsule())
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }

                        if !learned.mutedHandles.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("MUTED HANDLES")
                                    .font(.caption2.weight(.bold))
                                    .tracking(0.6)
                                    .foregroundStyle(palette.metadata)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(learned.mutedHandles, id: \.self) { handle in
                                            Text("@\(handle)")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(palette.badgeText)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 5)
                                                .background(palette.badgeBackground, in: Capsule())
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }

                        if learned.promotedHandles.isEmpty && learned.mutedHandles.isEmpty {
                            Text("Use More Like This / Less Like This on X stories to train handle rankings automatically.")
                                .font(.footnote)
                                .foregroundStyle(palette.snippet)
                        }

                        if !learned.breakoutTopics.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("BREAKOUT TOPICS")
                                    .font(.caption2.weight(.bold))
                                    .tracking(0.6)
                                    .foregroundStyle(palette.metadata)
                                Text(learned.breakoutTopics.joined(separator: " · "))
                                    .font(.footnote)
                                    .foregroundStyle(palette.snippet)
                            }
                        }
                    } else if isLoading {
                        DotMatrixLoader(
                            label: "Loading learned signals…",
                            dotSize: 3.5,
                            spacing: 2.5,
                            axis: .horizontal
                        )
                        .padding(.vertical, 4)
                    } else {
                        Text("No learned X signals yet.")
                            .font(.footnote)
                            .foregroundStyle(palette.metadata)
                    }
                }

                Section("Seed Accounts (\(config.handles.count))") {
                    HStack(spacing: 8) {
                        TextField("@handle (e.g. karpathy)", text: $newHandle)
                            .noAutocapitalization()
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit { addHandle() }
                        Button("Add") {
                            addHandle()
                        }
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.accent)
                        .disabled(cleanedHandle(newHandle).isEmpty)
                    }

                    ForEach(config.handles, id: \.self) { handle in
                        HStack {
                            Text("@\(handle)")
                                .font(.subheadline.monospaced())
                                .foregroundStyle(palette.titleUnread)
                            Spacer()
                            Button(role: .destructive) {
                                config.handles.removeAll { $0.caseInsensitiveCompare(handle) == .orderedSame }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(palette.metadata)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section("Refresh Schedule") {
                    Picker("Refresh Every", selection: $config.refreshMinutes) {
                        ForEach(refreshOptions, id: \.self) { minutes in
                            Text(minutes >= 240 ? "\(minutes / 60) hr" : "\(minutes) min").tag(minutes)
                        }
                    }

                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            Spacer()
                            if isSaving {
                                ProgressView()
                            } else {
                                Text("Save X Feed Settings")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isSaving)

                    Button {
                        Task { await refreshNow() }
                    } label: {
                        HStack {
                            Spacer()
                            if isRefreshing {
                                ProgressView()
                            } else {
                                Label("Refresh X Feed Now", systemImage: "arrow.clockwise")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .foregroundStyle(palette.accent)
                    .disabled(isRefreshing)
                }
            }
            .navigationTitle("For You on X")
            .inlineNavigationBarTitle()
            .presentationDragIndicator(.visible)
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

    private func cleanedHandle(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
    }

    private func addHandle() {
        let h = cleanedHandle(newHandle)
        guard !h.isEmpty else { return }
        if !config.handles.contains(where: { $0.caseInsensitiveCompare(h) == .orderedSame }) {
            config.handles.insert(h, at: 0)
        }
        newHandle = ""
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let cfgTask = store.fetchXConfig()
            async let learnedTask = store.fetchXLearnedState()
            config = try await cfgTask
            learned = try await learnedTask
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() async {
        isSaving = true
        errorMessage = nil
        statusMessage = nil
        defer { isSaving = false }
        do {
            config = try await store.saveXConfig(config)
            statusMessage = "Saved X feed settings"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshNow() async {
        isRefreshing = true
        errorMessage = nil
        statusMessage = nil
        defer { isRefreshing = false }
        do {
            try await store.refreshXFeedNow()
            learned = try? await store.fetchXLearnedState()
            statusMessage = "Refreshed For You on X"
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
