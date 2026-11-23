import Darwin
import Foundation
import TermRemoteCore

/// Reads transcript-owned image media strictly inside an Antigravity conversation's brain directory.
///
/// Walks every path segment with `O_NOFOLLOW` directory descriptors and verifies regular-file
/// metadata before and after reading so symlinks and traversal outside the conversation fail closed.
struct TranscriptMediaReader {
    static let maxBytes = 4_194_304

    /// Returns `<brain>/<conversation-id>` for `<brain>/<conversation-id>/.system_generated/logs/transcript*.jsonl`.
    static func conversationRoot(for transcript: String) -> URL? {
        let logs = URL(fileURLWithPath: transcript).deletingLastPathComponent()
        guard logs.lastPathComponent == "logs" else { return nil }
        let generated = logs.deletingLastPathComponent()
        guard generated.lastPathComponent == ".system_generated" else { return nil }
        return generated.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
    }

    static func isInsideConversation(path: String, transcript: String?) -> Bool {
        guard let transcript, let root = conversationRoot(for: transcript), path.hasPrefix("/") else { return false }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        guard ["png", "jpg", "jpeg"].contains(ext) else { return false }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
        return resolved.hasPrefix(root.path + "/")
    }

    func read(transcript: String, mediaPath: String) throws -> Data {
        guard let root = Self.conversationRoot(for: transcript), mediaPath.hasPrefix("/") else { throw unavailable() }
        let standardized = URL(fileURLWithPath: mediaPath).standardizedFileURL.path
        let prefix = root.path + "/"
        let relative: String
        if standardized.hasPrefix(prefix) {
            relative = String(standardized.dropFirst(prefix.count))
        } else {
            let resolved = URL(fileURLWithPath: mediaPath).resolvingSymlinksInPath().standardizedFileURL.path
            guard resolved.hasPrefix(prefix) else { throw unavailable() }
            relative = String(resolved.dropFirst(prefix.count))
        }
        let parts = relative.split(separator: "/").map(String.init)
        guard !parts.isEmpty, parts.count <= 64,
              !parts.contains(".."), !parts.contains("."),
              ["png", "jpg", "jpeg"].contains(URL(fileURLWithPath: relative).pathExtension.lowercased()) else {
            throw unavailable()
        }
        var directory = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw unavailable() }
        defer { close(directory) }
        for component in parts.dropLast() {
            let next = openat(directory, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { throw unavailable() }
            close(directory)
            directory = next
        }
        let file = openat(directory, parts.last!, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw unavailable() }
        defer { close(file) }
        var before = stat()
        guard fstat(file, &before) == 0,
              before.st_mode & S_IFMT == S_IFREG,
              before.st_size > 0,
              before.st_size <= Self.maxBytes else {
            throw unavailable()
        }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            try Task.checkCancellation()
            let count = Darwin.read(file, &buffer, buffer.count)
            guard count >= 0 else { throw unavailable() }
            if count == 0 { break }
            guard result.count + count <= Self.maxBytes else { throw unavailable() }
            result.append(contentsOf: buffer.prefix(count))
        }
        var after = stat()
        guard fstat(file, &after) == 0,
              before.st_size == after.st_size,
              result.count == Int(after.st_size),
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else {
            throw unavailable()
        }
        return result
    }

    private func unavailable() -> BridgeError {
        BridgeError("image_unavailable", "This recorded image is unavailable.", status: 404)
    }
}
