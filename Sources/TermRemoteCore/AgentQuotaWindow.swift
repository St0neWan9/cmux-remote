import Foundation

/// One rolling or model-specific quota window reported passively by a local Agent CLI.
public struct AgentQuotaWindow: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    /// Machine-readable category: `"five_hour"`, `"weekly"`, `"model"`, `"credits"`, or `"other"`.
    public let scope: String
    public let model: String?
    public let windowMinutes: Int?
    /// Remaining share of this window in `0...100`.
    public let remainingPercent: Double?
    /// Consumed share of this window in `0...100`.
    public let usedPercent: Double?
    /// Remaining numeric balance when the agent reports an amount rather than a fraction (e.g. credits).
    public let remainingAmount: Double?
    public let resetsAt: Date?
    public let disabled: Bool?

    public init(
        id: String,
        label: String,
        scope: String,
        model: String? = nil,
        windowMinutes: Int? = nil,
        remainingPercent: Double? = nil,
        usedPercent: Double? = nil,
        remainingAmount: Double? = nil,
        resetsAt: Date? = nil,
        disabled: Bool? = nil
    ) {
        self.id = id
        self.label = label
        self.scope = scope
        self.model = model
        self.windowMinutes = windowMinutes
        self.remainingPercent = remainingPercent.map { min(100, max(0, $0)) }
        self.usedPercent = usedPercent.map { min(100, max(0, $0)) }
        self.remainingAmount = remainingAmount
        self.resetsAt = resetsAt
        self.disabled = disabled
    }
}
