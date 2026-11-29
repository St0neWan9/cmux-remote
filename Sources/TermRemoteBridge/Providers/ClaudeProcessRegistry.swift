import Foundation
import Darwin
import TermRemoteCore

/// Claude Code's own process registry: one owner metadata file per running
/// process, keyed by pid. It never contains conversation text, and it is only
/// consulted for a pid that a provider proves is the terminal's foreground.
public struct ClaudeProcessRegistry: Sendable {
    public struct Binding: Sendable, Equatable {
        public let pid: Int
        public let sessionID: String
        public let cwd: String
        public let status: String
        public let transcript: String

        /// The phone's conversation state for this registry status.
        ///
        /// Claude writes `shell` when its turn has finished but a background shell it started is
        /// still running; it is waiting for the person, so it is idle, not working. Only `busy`
        /// and statuses this Bridge does not know yet are reported as working.
        public var conversationState: String {
            switch status {
            case "idle", "shell": return "idle"
            default: return "working"
            }
        }
    }

    private struct Record: Decodable {
        let pid: Int
        let sessionId: String
        let cwd: String
        let status: String?
        let procStart: String?
    }

    private let home: URL
    private let processConfigDirectory: @Sendable (Int) -> String?

    public init(home: URL, processConfigDirectory: (@Sendable (Int) -> String?)? = nil) {
        self.home = home.resolvingSymlinksInPath().standardizedFileURL
        self.processConfigDirectory = processConfigDirectory ?? Self.readProcessClaudeConfigDirectory
    }

    /// A binding only when the registry file is a regular owner file, names the
    /// same pid, and the derived transcript exists under an authorized root.
    public func binding(pid: Int, cwd expectedCwd: String?, roots: [URL]) -> Binding? {
        guard pid > 0 else { return nil }
        let resolvedRoots = roots.map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
        let defaultClaudeRoot = home.appendingPathComponent(".claude").resolvingSymlinksInPath().standardizedFileURL.path
        let claudeRootAuthorized = resolvedRoots.contains(defaultClaudeRoot)

        for candidate in candidateConfigDirectories(pid: pid, resolvedRoots: resolvedRoots) {
            let file = candidate.url.appendingPathComponent("sessions/\(pid).json")
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let resolvedFile = file.resolvingSymlinksInPath().standardizedFileURL.path
            guard resolvedFile.hasPrefix(candidate.url.path + "/sessions/"),
                  let data = try? Data(contentsOf: file), data.count <= 65_536,
                  let record = try? JSONDecoder().decode(Record.self, from: data),
                  record.pid == pid, UUID(uuidString: record.sessionId) != nil,
                  record.cwd.hasPrefix("/") else { continue }
            if let expectedCwd, !expectedCwd.isEmpty {
                let actual = URL(fileURLWithPath: record.cwd).standardizedFileURL.path
                let expected = URL(fileURLWithPath: expectedCwd).standardizedFileURL.path
                let resolvedActual = URL(fileURLWithPath: record.cwd).resolvingSymlinksInPath().standardizedFileURL.path
                let resolvedExpected = URL(fileURLWithPath: expectedCwd).resolvingSymlinksInPath().standardizedFileURL.path
                guard actual == expected || resolvedActual == resolvedExpected else { continue }
            }
            let transcriptURL = URL(fileURLWithPath: transcriptPath(configDirectory: candidate.url, cwd: record.cwd, sessionID: record.sessionId))
            // A long conversation is still a valid binding: history reads bounded windows, not the whole file.
            // The cap only rejects an implausible registry entry, not a real transcript.
            guard let transcriptValues = try? transcriptURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  transcriptValues.isRegularFile == true, transcriptValues.isSymbolicLink != true,
                  let size = transcriptValues.fileSize, size >= 0, size <= 1_073_741_824 else { continue }
            let resolvedTranscript = transcriptURL.resolvingSymlinksInPath().standardizedFileURL.path
            let inConfiguredRoots = resolvedRoots.contains { resolvedTranscript.hasPrefix($0 + "/") }
            let inProcessConfigProjects = candidate.fromProcessEnv
                && claudeRootAuthorized
                && candidate.url.path.hasPrefix(home.path + "/")
                && resolvedTranscript.hasPrefix(candidate.url.path + "/projects/")
            guard inConfiguredRoots || inProcessConfigProjects else { continue }
            return Binding(pid: pid, sessionID: record.sessionId, cwd: record.cwd,
                           status: record.status ?? "unknown", transcript: resolvedTranscript)
        }
        return nil
    }

    /// Claude names its project directory by replacing every non-alphanumeric
    /// character in the working directory with a dash. Verified against 16/16
    /// local sessions on 2026-11-19; a missing file means no binding.
    func transcriptPath(cwd: String, sessionID: String) -> String {
        transcriptPath(configDirectory: home.appendingPathComponent(".claude"), cwd: cwd, sessionID: sessionID)
    }

    func transcriptPath(configDirectory: URL, cwd: String, sessionID: String) -> String {
        let encoded = String(cwd.map { character in
            character.isASCII && (character.isLetter || character.isNumber) ? character : "-"
        })
        return configDirectory.appendingPathComponent("projects/\(encoded)/\(sessionID).jsonl").path
    }

    private func candidateConfigDirectories(pid: Int, resolvedRoots: [String]) -> [(url: URL, fromProcessEnv: Bool)] {
        var candidates: [(url: URL, fromProcessEnv: Bool)] = []
        var seen = Set<String>()
        if let raw = processConfigDirectory(pid)?.trimmingCharacters(in: .whitespacesAndNewlines),
           raw.hasPrefix("/"), !raw.contains("\u{0}"), raw.utf8.count <= 4_096 {
            let resolved = URL(fileURLWithPath: raw).resolvingSymlinksInPath().standardizedFileURL
            let allowed = resolved.path.hasPrefix(home.path + "/")
                || resolvedRoots.contains { resolved.path == $0 || resolved.path.hasPrefix($0 + "/") }
            if allowed, seen.insert(resolved.path).inserted {
                candidates.append((resolved, true))
            }
        }
        let defaultDir = home.appendingPathComponent(".claude").resolvingSymlinksInPath().standardizedFileURL
        if seen.insert(defaultDir.path).inserted {
            candidates.append((defaultDir, false))
        }
        return candidates
    }

    /// Reads `CLAUDE_CONFIG_DIR` from a same-user process environment via Darwin `KERN_PROCARGS2`,
    /// bounded to 1 MiB. Never exposes other environment variables.
    private static func readProcessClaudeConfigDirectory(_ pid: Int) -> String? {
        #if os(macOS)
        guard pid > 0 else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid_t(pid)]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size, size <= 1_048_576 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &size, nil, 0) == 0,
              size > MemoryLayout<Int32>.size else { return nil }
        return parseClaudeConfigDirectory(fromProcArgs2: buffer.prefix(size))
        #else
        return nil
        #endif
    }

    static func parseClaudeConfigDirectory<C: Collection>(fromProcArgs2 bytes: C) -> String? where C.Element == UInt8 {
        let data = Array(bytes)
        guard data.count > MemoryLayout<Int32>.size else { return nil }
        let argc = data.withUnsafeBytes { raw in
            raw.loadUnaligned(fromByteOffset: 0, as: Int32.self)
        }
        guard argc >= 0, argc <= 4_096 else { return nil }
        var index = MemoryLayout<Int32>.size
        // Skip exec_path C-string and alignment NUL bytes.
        while index < data.count, data[index] != 0 { index += 1 }
        while index < data.count, data[index] == 0 { index += 1 }
        // Skip argc argument C-strings.
        for _ in 0..<Int(argc) {
            guard index < data.count else { return nil }
            while index < data.count, data[index] != 0 { index += 1 }
            index += 1
        }
        while index < data.count, data[index] == 0 { index += 1 }
        let prefix = Array("CLAUDE_CONFIG_DIR=".utf8)
        while index < data.count, data[index] != 0 {
            let start = index
            while index < data.count, data[index] != 0 { index += 1 }
            let end = index
            index += 1
            let length = end - start
            if length > prefix.count, length - prefix.count <= 4_096,
               data[start..<(start + prefix.count)].elementsEqual(prefix) {
                let value = String(decoding: data[(start + prefix.count)..<end], as: UTF8.self)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }
}
