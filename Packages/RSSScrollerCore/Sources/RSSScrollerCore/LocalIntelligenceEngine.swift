import Foundation

/// Pure-Swift local fallback engine powering Dedupe & Triage instantaneously in Demo Mode or offline.
public enum LocalIntelligenceEngine {
    private static let stopwords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "from", "are", "was", "were",
        "how", "why", "what", "when", "new", "into", "over", "about", "after", "your"
    ]

    public static func titleTokens(_ title: String) -> Set<String> {
        let lower = title.lowercased()
        let words = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return Set(words.filter { $0.count > 2 && !stopwords.contains($0) })
    }

    public static func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let inter = a.intersection(b).count
        guard inter > 0 else { return 0 }
        return Double(inter) / Double(a.union(b).count)
    }

    public static func cluster(
        entries: [RSSEntry],
        cannotLink: Set<String> = []
    ) -> [StoryCluster] {
        var used: Set<Int> = []
        var clusters: [StoryCluster] = []
        let tokensByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, titleTokens($0.title)) })

        for i in entries.indices {
            let base = entries[i]
            if used.contains(base.id) { continue }
            var group = [base]
            for j in entries.index(after: i)..<entries.endIndex {
                let cand = entries[j]
                if used.contains(cand.id) || cand.feedId == base.feedId { continue }
                if !cannotLink.isEmpty && group.contains(where: {
                    cannotLink.contains(pairIdentifier($0.id, cand.id))
                }) { continue }
                if abs(base.publishedAt.timeIntervalSince(cand.publishedAt)) > 72 * 3600 { continue }
                let sim = jaccard(tokensByID[base.id] ?? [], tokensByID[cand.id] ?? [])
                if sim >= 0.52 {
                    group.append(cand)
                    used.insert(cand.id)
                }
            }
            if group.count >= 2 {
                used.insert(base.id)
                let sorted = group.sorted { $0.content.count > $1.content.count }
                let primary = sorted[0]
                let key = sorted.map { String($0.id) }.sorted().joined(separator: "-")
                clusters.append(
                    StoryCluster(
                        clusterId: "local-\(key)",
                        primaryArticleId: primary.id,
                        memberIds: sorted.map(\.id),
                        divergenceNote: "",
                        reason: "\(sorted.count) sources covering the same story"
                    )
                )
            }
        }
        return clusters
    }

    public static func scoreTriage(
        entries: [RSSEntry],
        clusters: [StoryCluster],
        feedBias: [Int: Double] = [:],
        overrides: [Int: TriageBucket] = [:]
    ) -> [TriagePrediction] {
        var clusterSize: [Int: Int] = [:]
        for c in clusters {
            for m in c.memberIds { clusterSize[m] = max(clusterSize[m] ?? 1, c.memberIds.count) }
        }
        return entries.map { entry in
            if let override = overrides[entry.id] {
                let fixed: Double = override == .mustRead ? 92 : (override == .skim ? 55 : 18)
                return TriagePrediction(
                    articleId: entry.id,
                    bucket: override,
                    score: fixed,
                    reason: "Adjusted by you · retraining local ranking",
                    userOverride: true
                )
            }
            var score = 50.0 + (feedBias[entry.feedId] ?? 0.0)
            var reasons: [String] = []
            let size = clusterSize[entry.id] ?? 1
            if size >= 2 {
                score += Double(min(18, (size - 1) * 8))
                reasons.append("Covered by \(size) of your feeds")
            }
            let rt = entry.effectiveReadingTimeMinutes
            if rt >= 4 {
                score += 10
                if reasons.isEmpty { reasons.append("In-depth \(rt)m read from \(entry.sourceTitle)") }
            } else if entry.snippet.count < 90 && !entry.isYouTubeVideo {
                score -= 9
                if reasons.isEmpty { reasons.append("Brief link post from \(entry.sourceTitle)") }
            }
            if entry.isYouTubeVideo {
                score += 6
                if reasons.isEmpty { reasons.append("Video from \(entry.sourceTitle)") }
            }
            score = max(1, min(99, score))
            let bucket: TriageBucket = score >= 62 ? .mustRead : (score >= 42 ? .skim : .skip)
            return TriagePrediction(
                articleId: entry.id,
                bucket: bucket,
                score: score,
                reason: reasons.first ?? "Fresh story from \(entry.sourceTitle)"
            )
        }.sorted { $0.score > $1.score }
    }

    public static func pairIdentifier(_ a: Int, _ b: Int) -> String {
        "\(min(a, b)):\(max(a, b))"
    }
}
