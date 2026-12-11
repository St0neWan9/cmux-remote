import Foundation

/// Local-only tracking metadata paired with a ``QuotaSpool`` entry so the Bridge can
/// distinguish frozen idle CLI sessions from live server-side quota updates (including
/// manual quota resets / reset cards within the same billing window).
///
/// Never stores credentials, raw session IDs, prompts, or working directories — only
/// truncated SHA-256 session tags, percentages, and timestamps.
public struct QuotaSpoolMeta: Codable, Sendable, Equatable {
    public static let maxTrackedSessions = 32

    public struct WindowReading: Codable, Sendable, Equatable {
        public var usedPercent: Double
        public var resetsAt: Date?

        public init(usedPercent: Double, resetsAt: Date? = nil) {
            self.usedPercent = usedPercent
            self.resetsAt = resetsAt
        }
    }

    public struct SessionRecord: Codable, Sendable, Equatable {
        public var updatedAt: Date
        public var windows: [String: WindowReading]

        public init(updatedAt: Date, windows: [String: WindowReading]) {
            self.updatedAt = updatedAt
            self.windows = windows
        }
    }

    /// Last timestamp each canonical window key actually changed value (never bumped by idle repeats).
    public var windowChangedAt: [String: Date]
    /// Last timestamp a verified downward reset (e.g. reset card) was accepted for each canonical window key.
    public var windowResetAt: [String: Date]
    /// Opaque hashed tag of the CLI session that last changed each canonical window key.
    public var windowOwnerSession: [String: String]
    /// Bounded LRU of the last reported readings per opaque CLI session tag.
    public var sessions: [String: SessionRecord]

    public init(
        windowChangedAt: [String: Date] = [:],
        windowResetAt: [String: Date] = [:],
        windowOwnerSession: [String: String] = [:],
        sessions: [String: SessionRecord] = [:]
    ) {
        self.windowChangedAt = windowChangedAt
        self.windowResetAt = windowResetAt
        self.windowOwnerSession = windowOwnerSession
        self.sessions = sessions
    }

    public mutating func pruneSessions(limit: Int = maxTrackedSessions) {
        guard sessions.count > limit else { return }
        let keep = sessions.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(limit)
        sessions = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }
}
