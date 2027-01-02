import RSSScrollerCore
import SwiftUI

struct AskArticleSheet: View {
    let entry: RSSEntry
    var initialPassage: String = ""
    var initialQuestion: String? = nil
    var onSeekVideo: ((Int) -> Void)? = nil

    private struct AskTurn: Identifiable {
        let id = UUID()
        let question: String
        let response: AskResponse
    }

    @Environment(ScrollerStore.self) private var store
    @Environment(\.classicPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var question: String = ""
    @State private var turns: [AskTurn] = []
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
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(palette.accent)
                                .frame(width: 3)
                            Text("“\(initialPassage)”")
                                .font(.footnote.italic())
                                .foregroundStyle(palette.snippet)
                                .lineLimit(4)
                        }
                        .padding(10)
                        .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                                .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                            .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        Button {
                            submit(question)
                        } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 30))
                                .foregroundStyle(question.trimmingCharacters(in: .whitespaces).isEmpty ? palette.metadata : palette.accent)
                        }
                        .buttonStyle(.plain)
                        .disabled(isAsking || question.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    if isAsking {
                        DotMatrixLoader(
                            label: "Checking article and related feeds…",
                            dotSize: 3.5,
                            spacing: 2.5,
                            axis: .horizontal
                        )
                        .padding(.vertical, 8)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    if !turns.isEmpty {
                        ForEach(turns) { turn in
                            VStack(alignment: .leading, spacing: 10) {
                                Divider().overlay(palette.hairline)
                                Text(turn.question)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.accent)
                                responseView(turn.response)
                            }
                        }
                    }
                }
                .padding(ClassicLayout.cardInset(isCompact: false))
            }
            .background(palette.background)
            .navigationTitle("Grounded Q&A")
            .inlineNavigationBarTitle()
            .presentationDragIndicator(.visible)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !turns.isEmpty {
                        Button("Clear") {
                            turns = []
                            errorMessage = nil
                        }
                    }
                }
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
                        let tsSeconds = entry.isYouTubeVideo
                            ? (YouTubeTimestampParser.parseFirstTimestampSeconds(in: cite.quote)
                               ?? YouTubeTimestampParser.parseFirstTimestampSeconds(in: cite.context))
                            : nil
                        VStack(alignment: .leading, spacing: 5) {
                            Text("“\(cite.quote)”")
                                .font(.footnote.italic())
                                .foregroundStyle(palette.titleUnread.opacity(0.9))
                            HStack(spacing: 8) {
                                if !cite.context.isEmpty {
                                    Text(cite.context)
                                        .font(.caption)
                                        .foregroundStyle(palette.metadata)
                                }
                                Spacer()
                                if let sec = tsSeconds, let onSeekVideo {
                                    Button {
                                        onSeekVideo(sec)
                                        dismiss()
                                    } label: {
                                        Label("Jump to \(YouTubeTimestampParser.formatSeconds(sec))", systemImage: "play.circle.fill")
                                            .font(.caption.weight(.semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(palette.accent)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.elevatedBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                            .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
        let contextualQuestion: String
        if let last = turns.last {
            let priorSummary = String(last.response.answer.prefix(240))
            contextualQuestion = "Follow-up on previous Q&A (Q: \(last.question) | A: \(priorSummary)): \(trimmed)"
        } else {
            contextualQuestion = trimmed
        }
        question = ""
        Task {
            defer { isAsking = false }
            do {
                let resp = try await store.askArticle(
                    entry: entry,
                    question: contextualQuestion,
                    highlightedPassage: initialPassage
                )
                turns.append(AskTurn(question: trimmed, response: resp))
                store.recordBehavior(entryId: entry.id, eventType: .ask, value: 1.0)
            } catch {
                errorMessage = error.localizedDescription
                question = trimmed
            }
        }
    }
}
