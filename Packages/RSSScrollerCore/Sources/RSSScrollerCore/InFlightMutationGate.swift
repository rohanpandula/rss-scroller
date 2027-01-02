import Foundation

/// Token-safe registry that coalesces identical in-flight mutations so double-taps
/// cannot fire duplicate requests and stale completions cannot remove a newer registration.
public struct InFlightMutationGate: Sendable {
    private var active: [String: UUID] = [:]

    public init() {}

    /// Marks `key` as active and returns a unique ownership token, or `nil` if `key` is already in flight.
    public mutating func begin(key: String) -> UUID? {
        guard active[key] == nil else { return nil }
        let token = UUID()
        active[key] = token
        return token
    }

    /// Releases `key` only if `token` still owns it.
    @discardableResult
    public mutating func finish(key: String, token: UUID) -> Bool {
        guard active[key] == token else { return false }
        active.removeValue(forKey: key)
        return true
    }

    public func isInFlight(key: String) -> Bool {
        active[key] != nil
    }

    public mutating func reset() {
        active.removeAll()
    }
}

/// Coordinates overlapping `syncAll(triggerServerRefresh:)` calls so weaker refreshes
/// coalesce cleanly and stronger refreshes upgrade to a guaranteed trailing server refresh.
public struct SyncRefreshCoalescer: Sendable {
    public enum Decision: Equatable, Sendable {
        case startNow
        case coalesce
        case queuedTrailingRefresh
    }

    public private(set) var isRunning = false
    public private(set) var runningIncludesServerRefresh = false
    public private(set) var pendingServerRefresh = false
    public private(set) var pendingMetadataRefresh = false

    public init() {}

    public mutating func request(triggerServerRefresh: Bool) -> Decision {
        if !isRunning {
            isRunning = true
            runningIncludesServerRefresh = triggerServerRefresh
            pendingServerRefresh = false
            pendingMetadataRefresh = false
            return .startNow
        }

        if triggerServerRefresh && !runningIncludesServerRefresh && !pendingServerRefresh {
            pendingServerRefresh = true
            return .queuedTrailingRefresh
        }

        return .coalesce
    }

    /// Marks that server-side library metadata (e.g. a newly subscribed or deleted feed) changed
    /// while a sync may already be in flight, guaranteeing a trailing fetch starts after completion.
    public mutating func markMetadataDirty() {
        if isRunning {
            pendingMetadataRefresh = true
        }
    }

    /// Marks the active sync finished. Returns the trailing `triggerServerRefresh` mode if another
    /// sync must start immediately, or `nil` when completely idle.
    public mutating func finishNextMode() -> Bool? {
        if pendingServerRefresh {
            pendingServerRefresh = false
            pendingMetadataRefresh = false
            isRunning = true
            runningIncludesServerRefresh = true
            return true
        }
        if pendingMetadataRefresh {
            pendingMetadataRefresh = false
            isRunning = true
            runningIncludesServerRefresh = false
            return false
        }
        isRunning = false
        runningIncludesServerRefresh = false
        return nil
    }

    /// Convenience wrapper for callers that only check whether a trailing server refresh is queued.
    public mutating func finish() -> Bool {
        finishNextMode() != nil
    }

    public mutating func reset() {
        isRunning = false
        runningIncludesServerRefresh = false
        pendingServerRefresh = false
        pendingMetadataRefresh = false
    }
}
