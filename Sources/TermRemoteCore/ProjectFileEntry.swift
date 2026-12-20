import Foundation

/// One direct child inside a project directory returned by the Bridge's bounded file browser.
public struct ProjectFileEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let size: Int?

    public init(name: String, path: String, isDirectory: Bool, size: Int? = nil) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
    }
}
