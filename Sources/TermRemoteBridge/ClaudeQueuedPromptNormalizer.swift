import Foundation

/// A prompt sent while Claude is working is stored as a queued-command attachment, not a user record.
/// Present the person's prompt (including `/goal` commands recorded as `auto-continuation` `Goal set: ...`
/// attachments) as the user message it is; one output line per input line keeps line indexes stable.
struct ClaudeQueuedPromptNormalizer: Sendable {
    func normalize(_ lines: [String]) -> [String] { lines.map(normalize) }
    func normalize(_ line: String) -> String {
        guard line.utf8.count <= 4_194_304, line.contains("\"queued_command\""),
              let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
              object["type"] as? String == "attachment",
              let attachment = object["attachment"] as? [String: Any], attachment["type"] as? String == "queued_command",
              let rawPrompt = attachment["prompt"] else { return line }
        let originKind = (attachment["origin"] as? [String: Any])?["kind"] as? String
        let isHuman = originKind == "human" || attachment["humanTurn"] as? Bool == true
        let content: Any
        if isHuman, rawPrompt is String || rawPrompt is [Any] {
            content = rawPrompt
        } else if let text = rawPrompt as? String, let goalCommand = Self.goalCommand(from: text) {
            content = goalCommand
        } else {
            return line
        }
        var user: [String: Any] = ["type": "user", "message": ["role": "user", "content": content], "isMeta": false]
        for key in ["uuid", "parentUuid", "timestamp", "sessionId", "cwd", "isSidechain", "userType"] { if let value = object[key] { user[key] = value } }
        guard let data = try? JSONSerialization.data(withJSONObject: user), let text = String(data: data, encoding: .utf8) else { return line }
        return text
    }

    /// Rewrites Claude's mid-turn `/goal` continuation prompt (`"Goal set: <condition>"`) back into
    /// `"/goal <condition>"` so it renders in chronological order and matches the phone's outgoing prompt.
    private static func goalCommand(from prompt: String) -> String? {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Goal set: ", "Goal updated: "] where trimmed.hasPrefix(prefix) {
            let condition = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !condition.isEmpty else { return nil }
            return "/goal " + condition
        }
        if trimmed == "Goal cleared" || trimmed.hasPrefix("Goal cleared:") {
            return "/goal clear"
        }
        return nil
    }
}
