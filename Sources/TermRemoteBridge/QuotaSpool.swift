import Foundation
import Darwin
import TermRemoteCore

/// Owner-only bounded spool for passive quota snapshots written by CLI `statusLine` collectors.
///
/// Only sanitized quota percentages, reset timestamps and plan tiers are persisted — never
/// credentials, emails, working directories or prompts.
public struct QuotaSpool: Sendable {
    private static let allowedAgents: Set<String> = ["claude", "antigravity", "codex"]
    private static let maxFileBytes = 65_536
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory.resolvingSymlinksInPath().standardizedFileURL
    }

    public func write(_ entry: AgentQuotaEntry) throws {
        guard Self.allowedAgents.contains(entry.agent) else {
            throw BridgeError("invalid_input", "Unsupported agent for quota storage.", status: 422)
        }
        try ensureDirectory()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(entry)
        guard data.count <= Self.maxFileBytes else {
            throw BridgeError("too_large", "Quota payload exceeds storage limit.", status: 413)
        }
        let target = directory.appendingPathComponent("\(entry.agent).json")
        let temporary = directory.appendingPathComponent(".\(entry.agent)-\(UUID().uuidString).tmp")
        let fd = Darwin.open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw BridgeError("quota_unavailable", "Unable to stage quota snapshot.", status: 500) }
        do {
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary, backupItemName: nil, options: [.usingNewMetadataOnly])
        } else {
            try FileManager.default.moveItem(at: temporary, to: target)
        }
    }

    public func read(agent: String) -> AgentQuotaEntry? {
        guard Self.allowedAgents.contains(agent) else { return nil }
        let file = directory.appendingPathComponent("\(agent).json")
        let fd = Darwin.open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0,
              info.st_uid == getuid(),
              (info.st_mode & S_IFMT) == S_IFREG,
              (info.st_mode & 0o077) == 0,
              info.st_size > 0, info.st_size <= Self.maxFileBytes,
              let data = try? handle.readToEnd(), !data.isEmpty else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let entry = try? decoder.decode(AgentQuotaEntry.self, from: data),
              entry.agent == agent else { return nil }
        return entry
    }

    private func ensureDirectory() throws {
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        var info = stat()
        guard lstat(directory.path, &info) == 0,
              info.st_uid == getuid(),
              (info.st_mode & S_IFMT) == S_IFDIR,
              (info.st_mode & 0o077) == 0 else {
            throw BridgeError("quota_unavailable", "Quota directory permissions are invalid.", status: 500)
        }
    }
}
