import Foundation

public struct VisibleDiscussionComment: Identifiable, Hashable, Sendable {
    public let comment: DiscussionComment
    public let isCollapsed: Bool
    public let hiddenDescendantCount: Int
    public let totalDescendantCount: Int
    public let rootCommentID: String

    public var id: String { comment.id }

    public init(
        comment: DiscussionComment,
        isCollapsed: Bool,
        hiddenDescendantCount: Int,
        totalDescendantCount: Int,
        rootCommentID: String
    ) {
        self.comment = comment
        self.isCollapsed = isCollapsed
        self.hiddenDescendantCount = hiddenDescendantCount
        self.totalDescendantCount = totalDescendantCount
        self.rootCommentID = rootCommentID
    }
}

/// Pure-Swift tree traversal helpers for pre-order DFS Hacker News / Reddit comment lists.
public enum DiscussionTreeHelper {
    public static func visibleComments(
        from all: [DiscussionComment],
        collapsedIDs: Set<String>
    ) -> [VisibleDiscussionComment] {
        var result: [VisibleDiscussionComment] = []
        result.reserveCapacity(all.count)

        var currentRootID = ""
        var i = 0
        while i < all.count {
            let c = all[i]
            if c.depth == 0 || currentRootID.isEmpty {
                currentRootID = c.id
            }

            // Find end of this comment's descendant subtree
            var j = i + 1
            while j < all.count && all[j].depth > c.depth {
                j += 1
            }
            let totalDescendants = j - i - 1
            let isCollapsed = collapsedIDs.contains(c.id)

            result.append(
                VisibleDiscussionComment(
                    comment: c,
                    isCollapsed: isCollapsed,
                    hiddenDescendantCount: isCollapsed ? totalDescendants : 0,
                    totalDescendantCount: totalDescendants,
                    rootCommentID: currentRootID
                )
            )

            i = isCollapsed ? j : (i + 1)
        }
        return result
    }

    public static func allRootCommentIDs(in all: [DiscussionComment]) -> Set<String> {
        var ids = Set<String>()
        for c in all where c.depth == 0 {
            ids.insert(c.id)
        }
        return ids
    }
}
