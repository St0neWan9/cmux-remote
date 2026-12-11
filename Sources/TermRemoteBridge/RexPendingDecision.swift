import Foundation
import CryptoKit
import TermRemoteCore

/// A pending interactive prompt detected on a live Rex Agent terminal (Claude `AskUserQuestion`,
/// standard permission dialog, or plain continue/cancel notice), bound to that exact conversation
/// and terminal screen state.
struct RexPendingDecision: Sendable {
    enum Kind: String, Sendable {
        case permissionRequest
        case question
    }

    let id: String
    let sessionID: String
    let agent: String
    let workspaceID: String
    let terminalID: String
    let title: String
    let screenText: String
    let kind: Kind
    let allowKeys: [String]
    let choices: [(label: String, key: String)]
    let ask: AskUserQuestionRequest?

    var payload: JSONValue {
        let workstream = "cmux-feed-v1:"
            + Data(agent.utf8).base64EncodedString()
            + ":"
            + Data(sessionID.utf8).base64EncodedString()
        switch kind {
        case .permissionRequest:
            let excerpt = Self.excerpt(screenText)
            return .object([
                "request_id": .string(id),
                "kind": .string(kind.rawValue),
                "status": .string("pending"),
                "source": .string(agent),
                "workspace_id": .string(workspaceID),
                "workstream_id": .string(workstream),
                "title": .string(title),
                "body": .string(excerpt),
                "tool_name": .string("Permission"),
                "tool_input": .string(excerpt),
                "available_modes": .array([.string("once"), .string("deny")]),
            ])
        case .question where ask != nil:
            return .object([
                "request_id": .string(id),
                "kind": .string(kind.rawValue),
                "status": .string("pending"),
                "source": .string(agent),
                "workspace_id": .string(workspaceID),
                "workstream_id": .string(workstream),
                "title": .string(title),
                "questions": .array(ask?.formQuestions ?? []),
            ])
        case .question:
            let options: [JSONValue] = choices.map { .object(["id": .string($0.key), "label": .string($0.label)]) }
            let question: JSONValue = .object([
                "id": .string("continue"),
                "prompt": .string("终端正在等待你的选择"),
                "multi_select": .bool(false),
                "allow_custom": .bool(false),
                "allow_skip": .bool(false),
                "options": .array(options),
            ])
            return .object([
                "request_id": .string(id),
                "kind": .string(kind.rawValue),
                "status": .string("pending"),
                "source": .string(agent),
                "workspace_id": .string(workspaceID),
                "workstream_id": .string(workstream),
                "title": .string(title),
                "body": .string(Self.excerpt(screenText)),
                "questions": .array([question]),
            ])
        }
    }

    /// Translates fixed logical key names into raw terminal bytes for `RexProvider.write`.
    static func terminalBytes(for key: String) -> String? {
        switch key {
        case "enter": return "\r"
        case "escape": return "\u{1b}"
        case "right": return "\u{1b}[C"
        case "y": return "y"
        default:
            if key.count == 1, let ch = key.first, ("1"..."8").contains(ch) { return key }
            return nil
        }
    }

    /// Detects a recognized interactive dialog at the bottom of a live Rex Agent terminal.
    ///
    /// Reads the transcript's newest 1 MiB only when the screen bottom actually shows Claude's
    /// `Enter to select` / `Esc to cancel` footer, keeping ordinary `GET /v2/feed` ticks cheap.
    static func detect(
        entry: RexConversationSource.Entry,
        screenText: String
    ) -> RexPendingDecision? {
        let descriptor = entry.descriptor
        guard descriptor.writable, descriptor.kind != "terminal",
              let workspaceID = descriptor.workspaceID,
              let terminalID = descriptor.surfaceID else { return nil }

        let allNonEmpty = screenText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !allNonEmpty.isEmpty else { return nil }
        // Rex textSnapshot includes scrollback; inspect only the active bottom dialog region.
        let lines = Array(allNonEmpty.suffix(40))
        let tailText = lines.joined(separator: "\n")

        if descriptor.agent == "claude",
           lines.contains("Do you want to proceed?"),
           lines.contains("❯ 1. Yes") || lines.contains("❯\u{00a0}1. Yes"),
           lines.contains(where: { $0 == "3. No" || $0.hasPrefix("3. No, ") }),
           lines.suffix(6).contains(where: { $0.lowercased().contains("esc to cancel") }) {
            let id = decisionID(sessionID: descriptor.id, terminalID: terminalID, discriminator: "perm:" + tailText)
            return RexPendingDecision(
                id: id, sessionID: descriptor.id, agent: descriptor.agent,
                workspaceID: workspaceID, terminalID: terminalID, title: descriptor.title,
                screenText: tailText, kind: .permissionRequest, allowKeys: ["enter"],
                choices: [], ask: nil
            )
        }

        if descriptor.agent == "codex",
           lines.contains("Would you like to run the following command?"),
           lines.contains(where: { $0 == "› 1. Yes, proceed (y)" || $0 == "❯ 1. Yes, proceed (y)" }),
           lines.contains(where: { $0.hasPrefix("3. No") && $0.contains("(esc)") }) {
            let id = decisionID(sessionID: descriptor.id, terminalID: terminalID, discriminator: "perm:" + tailText)
            return RexPendingDecision(
                id: id, sessionID: descriptor.id, agent: descriptor.agent,
                workspaceID: workspaceID, terminalID: terminalID, title: descriptor.title,
                screenText: tailText, kind: .permissionRequest, allowKeys: ["y"],
                choices: [], ask: nil
            )
        }

        if descriptor.agent == "claude" {
            let footer = lines.suffix(4).joined(separator: " ").lowercased()
            if footer.contains("enter to select"), footer.contains("esc to cancel"),
               let ask = pendingAsk(transcriptPath: entry.transcript),
               ask.isFreshMenu(lines) {
                let id = decisionID(sessionID: descriptor.id, terminalID: terminalID, discriminator: "ask:" + ask.toolUseID)
                return RexPendingDecision(
                    id: id, sessionID: descriptor.id, agent: descriptor.agent,
                    workspaceID: workspaceID, terminalID: terminalID, title: descriptor.title,
                    screenText: tailText, kind: .question, allowKeys: [],
                    choices: [], ask: ask
                )
            }
        }

        if let notice = continueNotice(lines) {
            let id = decisionID(sessionID: descriptor.id, terminalID: terminalID, discriminator: "continue:" + tailText)
            return RexPendingDecision(
                id: id, sessionID: descriptor.id, agent: descriptor.agent,
                workspaceID: workspaceID, terminalID: terminalID, title: descriptor.title,
                screenText: tailText, kind: .question, allowKeys: ["enter", "escape"],
                choices: notice, ask: nil
            )
        }

        return nil
    }

    private static func pendingAsk(transcriptPath: String) -> AskUserQuestionRequest? {
        guard !transcriptPath.isEmpty,
              let handle = FileHandle(forReadingAtPath: transcriptPath) else { return nil }
        defer { try? handle.close() }
        let window: UInt64 = 1 << 20
        guard let size = try? handle.seekToEnd(), size > 0 else { return nil }
        try? handle.seek(toOffset: size > window ? size - window : 0)
        guard var data = try? handle.readToEnd(), !data.isEmpty else { return nil }
        if size > window, let newline = data.firstIndex(of: UInt8(ascii: "\n")) {
            data = data[data.index(after: newline)...]
        }
        return AskUserQuestionRequest.pending(in: data)
    }

    private static func continueNotice(_ lines: [String]) -> [(label: String, key: String)]? {
        let tail = lines.suffix(6).map { $0.lowercased() }
        let continues = tail.contains {
            $0.contains("enter to continue") || $0.contains("press enter to continue") || $0.contains("enter to confirm")
        }
        guard continues, tail.contains(where: { $0.contains("esc to cancel") || $0.contains("esc to go back") }) else {
            return nil
        }
        return [(label: "继续", key: "enter"), (label: "取消", key: "escape")]
    }

    private static func excerpt(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines).suffix(14)
        return lines.joined(separator: "\n")
    }

    private static func decisionID(sessionID: String, terminalID: String, discriminator: String) -> String {
        let digest = SHA256.hash(data: Data("\(sessionID):\(terminalID):\(discriminator)".utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return "rex-decision:" + hex
    }
}
