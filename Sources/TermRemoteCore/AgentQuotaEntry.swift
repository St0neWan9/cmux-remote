import Foundation

/// Passive quota status for one Agent family (`"claude"`, `"antigravity"`, or `"codex"`).
public struct AgentQuotaEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { agent }
    public let agent: String
    public let planTier: String?
    /// Where the snapshot came from: `"statusline"`, `"transcript"`, `"screen"`, or `"unavailable"`.
    public let source: String
    public let updatedAt: Date?
    public let windows: [AgentQuotaWindow]
    public let statuslineInstalled: Bool?
    /// How the local CLI session is billed: `"api"` or `"subscription"`. Absent when the CLI did
    /// not report it, which keeps older residents and snapshots decodable.
    public let billing: String?

    public init(
        agent: String,
        planTier: String? = nil,
        source: String,
        updatedAt: Date? = nil,
        windows: [AgentQuotaWindow] = [],
        statuslineInstalled: Bool? = nil,
        billing: String? = nil
    ) {
        self.agent = agent
        self.planTier = planTier
        self.source = source
        self.updatedAt = updatedAt
        self.windows = windows
        self.statuslineInstalled = statuslineInstalled
        self.billing = billing
    }
}
