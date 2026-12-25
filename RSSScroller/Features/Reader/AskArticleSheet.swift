import RSSScrollerCore
import SwiftUI

struct AskArticleSheet: View {
    let entry: RSSEntry
    var initialPassage: String = ""
    var initialQuestion: String? = nil

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var question: String = ""
    @State private var response: AskResponse?
    @State private var isAsking = false
    @State private var errorMessage: String?
    @State private var didAutoSubmit = false

    private var prompts: [String] {
        entry.isYouTubeVideo
            ? [
                "Summarize the key takeaways",
                "What claims or numbers stand out?",
                "What's the counterargument?",
                "What do my other feeds say?"
            ]
            : [
                "Is this claim sourced?",
                "What's the counterargument?",
                "Summarize the numbers",
                "What do my other feeds say?"
            ]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.isYouTubeVideo ? "ASK THE VIDEO" : "ASK THE ARTICLE")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(palette.accent)
                        Text(entry.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.titleUnread)
                            .lineLimit(2)
                    }

                    if !initialPassage.isEmpty {
                        HStack(alignment: .top, spacing: 10) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(palette.accent)
                                .frame(width: 3)
                            Text("“\(initialPassage)”")
                                .font(.footnote.italic())
                                .foregroundStyle(palette.snippet)
                                .lineLimit(4)
                        }
                        .padding(10)
                        .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                    }

                    // Quick 1-tap question chips
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(prompts, id: \.self) { chip in
                            Button {
                                question = chip
                                submit(chip)
                            } label: {
                                HStack {
                                    Text(chip)
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(palette.titleUnread)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.accent)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .disabled(isAsking)
                        }
                    }

                    // Custom question input
                    HStack(spacing: 8) {
                        TextField("Ask anything grounded in this story…", text: $question)
                            .submitLabel(.send)
                            .onSubmit { submit(question) }
                            .padding(11)
                            .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10))
                        Button {
                            submit(question)
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(question.trimmingCharacters(in: .whitespaces).isEmpty ? palette.metadata : palette.accent)
                        }
                        .disabled(isAsking || question.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    if isAsking {
                        HStack(spacing: 10) {
                            ProgressView().tint(palette.accent)
                            Text("Checking article and related feeds…")
                                .font(.footnote)
                                .foregroundStyle(palette.metadata)
                        }
                        .padding(.vertical, 8)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    if let response {
                        responseView(response)
                    }
                }
                .padding(18)
            }
            .background(palette.background)
            .navigationTitle("Grounded Q&A")
            .inlineNavigationBarTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                if !didAutoSubmit, let q = initialQuestion?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
                    didAutoSubmit = true
                    question = q
                    submit(q)
                }
            }
        }
    }

    private func responseView(_ resp: AskResponse) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider().overlay(palette.hairline)

            Text(resp.answer)
                .font(.system(size: 15.5))
                .lineSpacing(5)
                .foregroundStyle(palette.titleUnread)
                .textSelection(.enabled)

            if !resp.articleCitations.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(entry.isYouTubeVideo ? "FROM TRANSCRIPT" : "FROM THIS ARTICLE")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(palette.metadata)
                    ForEach(Array(resp.articleCitations.enumerated()), id: \.offset) { _, cite in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("“\(cite.quote)”")
                                .font(.footnote.italic())
                                .foregroundStyle(palette.titleUnread.opacity(0.9))
                            if !cite.context.isEmpty {
                                Text(cite.context)
                                    .font(.caption)
                                    .foregroundStyle(palette.metadata)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }

            if !resp.corpusCitations.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("FROM YOUR FEEDS")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(palette.accent)
                    ForEach(resp.corpusCitations) { cite in
                        Button {
                            dismiss()
                            store.openArticleByID(cite.entryId)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cite.feedTitle.uppercased())
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(palette.accent)
                                Text(cite.title)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(palette.titleUnread)
                                    .multilineTextAlignment(.leading)
                                if !cite.relevance.isEmpty {
                                    Text(cite.relevance)
                                        .font(.caption)
                                        .foregroundStyle(palette.metadata)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func submit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isAsking = true
        errorMessage = nil
        response = nil
        Task {
            defer { isAsking = false }
            do {
                response = try await store.askArticle(entry: entry, question: trimmed, highlightedPassage: initialPassage)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
