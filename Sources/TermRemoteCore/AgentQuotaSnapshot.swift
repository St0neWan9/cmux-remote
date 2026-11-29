import Foundation

/// Host-wide passive quota snapshot across Claude Code, Antigravity, and Codex.
public struct AgentQuotaSnapshot: Codable, Sendable, Equatable {
    public let agents: [AgentQuotaEntry]
    public let collectedAt: Date

    public init(agents: [AgentQuotaEntry], collectedAt: Date = Date()) {
        self.agents = agents
        self.collectedAt = collectedAt
    }
}
