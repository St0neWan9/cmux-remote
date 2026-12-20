import Foundation

/// A bounded listing of one directory inside a conversation's project root.
public struct ProjectDirectorySnapshot: Codable, Sendable, Equatable {
    /// Relative directory path from the project root (`""` for the root itself).
    public let path: String
    public let entries: [ProjectFileEntry]
    public let truncated: Bool

    public init(path: String, entries: [ProjectFileEntry], truncated: Bool) {
        self.path = path
        self.entries = entries
        self.truncated = truncated
    }
}
