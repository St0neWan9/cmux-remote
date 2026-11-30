import Foundation
import TermRemoteCore

/// Explicit, reversible installer for passive `statusLine` quota collectors in
/// Claude Code (`~/.claude/settings.json`) and Antigravity (`~/.gemini/antigravity-cli/settings.json`).
///
/// Any existing user `statusLine.command` is wrapped via `--chain <base64>` and restored verbatim
/// on removal. No unknown keys are added to the agent's settings schema.
public struct QuotaStatusLineInstaller: Sendable {
    public enum Outcome: String, Sendable, Equatable {
        case installed
        case removed
        case unchanged
        case skipped
    }

    public static let supportedAgents = ["claude", "antigravity"]
    private static let maxSettingsBytes = 1_048_576
    private static let chainPrefix = "--chain "

    public init() {}

    public func settingsFile(for agent: String, home: URL) -> URL? {
        switch agent {
        case "claude":
            return home.appendingPathComponent(".claude/settings.json")
        case "antigravity":
            return home.appendingPathComponent(".gemini/antigravity-cli/settings.json")
        default:
            return nil
        }
    }

    public func isInstalled(agent: String, home: URL) -> Bool {
        guard let file = settingsFile(for: agent, home: home),
              let data = try? Data(contentsOf: file), data.count <= Self.maxSettingsBytes,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let statusLine = root["statusLine"] as? [String: Any],
              let command = statusLine["command"] as? String else {
            return false
        }
        return command.contains(AgentQuotaService.statusLineMarker)
    }

    public func install(agent: String, home: URL, executable: String, statePath: String, dryRun: Bool = false) throws -> Outcome {
        try modify(agent: agent, home: home, install: true, executable: executable, statePath: statePath, dryRun: dryRun)
    }

    public func remove(agent: String, home: URL, dryRun: Bool = false) throws -> Outcome {
        try modify(agent: agent, home: home, install: false, executable: "", statePath: "", dryRun: dryRun)
    }

    /// Extracts the base64-encoded chained original command from a tagged `statusLine` command, if any.
    public static func decodeChainedCommand(from taggedCommand: String) -> String? {
        guard let markerRange = taggedCommand.range(of: AgentQuotaService.statusLineMarker) else { return nil }
        let prefix = taggedCommand[..<markerRange.lowerBound]
        guard let chainRange = prefix.range(of: chainPrefix) else { return nil }
        let token = prefix[chainRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, let data = Data(base64Encoded: token),
              let original = String(data: data, encoding: .utf8), !original.isEmpty else {
            return nil
        }
        return original
    }

    private func modify(agent: String, home: URL, install: Bool, executable: String, statePath: String, dryRun: Bool) throws -> Outcome {
        guard let file = settingsFile(for: agent, home: home) else {
            throw BridgeError("invalid_input", "Choose claude or antigravity for statusLine quota collection.", status: 422)
        }
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: file.path)
        if !exists {
            guard install, fm.fileExists(atPath: file.deletingLastPathComponent().path) else {
                return .skipped
            }
        }
        var root: [String: Any]
        if exists {
            let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
            guard values.isSymbolicLink != true else {
                throw BridgeError("invalid_config", "Refusing to modify a symlinked settings file.", status: 422)
            }
            let data = try Data(contentsOf: file)
            guard data.count <= Self.maxSettingsBytes,
                  let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw BridgeError("invalid_config", "The settings file is not a valid JSON object.", status: 422)
            }
            root = parsed
        } else {
            root = [:]
        }

        if install {
            var statusLine = root["statusLine"] as? [String: Any] ?? [:]
            let existingCommand = (statusLine["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let existingType = (statusLine["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let chainedOriginal: String?
            if let existingCommand, !existingCommand.isEmpty {
                if existingCommand.contains(AgentQuotaService.statusLineMarker) {
                    chainedOriginal = Self.decodeChainedCommand(from: existingCommand)
                } else {
                    chainedOriginal = existingCommand
                }
            } else {
                chainedOriginal = nil
            }
            let desired = buildCommand(agent: agent, executable: executable, statePath: statePath, chainedOriginal: chainedOriginal)
            let hasPriorCustomCommand = chainedOriginal != nil
            let needsTypeFix = existingType == nil || existingType!.isEmpty
            let needsAntigravityFlags = agent == "antigravity" && (
                (statusLine["enabled"] as? Bool) != true ||
                (!hasPriorCustomCommand && (statusLine["stack_with_default"] as? Bool) != true)
            )
            if existingCommand == desired, !needsTypeFix, !needsAntigravityFlags {
                return .unchanged
            }
            statusLine["type"] = needsTypeFix ? "command" : existingType
            statusLine["command"] = desired
            if agent == "antigravity" {
                statusLine["enabled"] = true
                if !hasPriorCustomCommand {
                    // Keep Antigravity's native status bar visible when our silent collector runs.
                    statusLine["stack_with_default"] = true
                }
            }
            root["statusLine"] = statusLine
        } else {
            guard var statusLine = root["statusLine"] as? [String: Any],
                  let existingCommand = statusLine["command"] as? String,
                  existingCommand.contains(AgentQuotaService.statusLineMarker) else {
                return .unchanged
            }
            if let original = Self.decodeChainedCommand(from: existingCommand) {
                statusLine["command"] = original
                root["statusLine"] = statusLine
            } else {
                root.removeValue(forKey: "statusLine")
            }
        }

        let output = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        guard output.count <= Self.maxSettingsBytes else {
            throw BridgeError("too_large", "The settings file exceeds the size limit.", status: 413)
        }
        if dryRun {
            return install ? .installed : .removed
        }
        if exists {
            let backup = file.appendingPathExtension("term-remote-backup")
            if !fm.fileExists(atPath: backup.path) {
                try fm.copyItem(at: file, to: backup)
            }
        }
        let temporary = file.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".tmp")
        try output.write(to: temporary, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        if exists {
            _ = try fm.replaceItemAt(file, withItemAt: temporary, backupItemName: nil, options: [.usingNewMetadataOnly])
        } else {
            try fm.moveItem(at: temporary, to: file)
        }
        return install ? .installed : .removed
    }

    private func buildCommand(agent: String, executable: String, statePath: String, chainedOriginal: String?) -> String {
        var command = "'\(Self.quote(executable))' quota-hook --agent \(agent) --state '\(Self.quote(statePath))'"
        if let chainedOriginal, !chainedOriginal.isEmpty {
            let encoded = Data(chainedOriginal.utf8).base64EncodedString()
            command += " \(Self.chainPrefix)\(encoded)"
        }
        command += " \(AgentQuotaService.statusLineMarker)"
        return command
    }

    private static func quote(_ value: String) -> String {
        value.replacingOccurrences(of: "'", with: "'\\''")
    }
}
