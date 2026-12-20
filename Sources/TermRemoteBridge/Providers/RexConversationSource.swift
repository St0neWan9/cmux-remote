import Foundation
import TermRemoteCore
import CmuxAgentChat

/// Conversations proved by a Rex block's foreground Agent process or hook record.
/// A terminal with no such proof stays a terminal; this source never guesses.
public actor RexConversationSource {
    public struct Entry: Sendable {
        public var descriptor: SessionDescriptor
        public let transcript: String
    }

    private let provider: RexProvider
    private let registry: ClaudeProcessRegistry
    private let antigravity: AntigravityProcessRegistry
    private let reader: TranscriptReader
    private let roots: [URL]
    private let hookSpool: RexHookSpool?
    private let attachments: TuiAttachmentStore?
    private let submitDelay: Duration
    private let decisionKeyPause: Duration
    /// Whether shell-only Rex blocks join the session list. Off until the phone
    /// has a way to present a terminal without a conversation.
    private let showsUnboundTerminals: Bool
    private let modelCatalog: ModelChoiceCatalog
    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var terminalByConversation: [String: String] = [:]
    private var pendingDecisions: [String: RexPendingDecision] = [:]
    /// Cached last-message timestamps keyed by transcript path, re-read only when file size grows.
    private var activityCache: [String: (size: Int, lastMessage: Date?)] = [:]
    private let maximumEntries = 200

    public init(provider: RexProvider, home: URL, transcriptRoots: [URL], reader: TranscriptReader,
                hookSpool: RexHookSpool? = nil, showsUnboundTerminals: Bool = false,
                antigravityRoot: URL? = nil, antigravityRegistry: AntigravityProcessRegistry? = nil,
                attachments: TuiAttachmentStore? = nil, submitDelay: Duration = .milliseconds(100),
                decisionKeyPause: Duration = .milliseconds(250)) {
        self.provider = provider
        self.registry = ClaudeProcessRegistry(home: home)
        self.antigravity = antigravityRegistry ?? AntigravityProcessRegistry(home: home, root: antigravityRoot)
        self.reader = reader
        self.roots = transcriptRoots.map { $0.resolvingSymlinksInPath().standardizedFileURL }
        self.hookSpool = hookSpool
        self.attachments = attachments
        self.submitDelay = submitDelay
        self.decisionKeyPause = decisionKeyPause
        self.modelCatalog = ModelChoiceCatalog(home: home)
        self.showsUnboundTerminals = showsUnboundTerminals
    }

    public func conversations() async throws -> [Entry] {
        let scan = try await provider.scanWorkspaces()
        return await conversations(using: scan)
    }

    private func conversations(using scan: RexProvider.WorkspaceScan) async -> [Entry] {
        let targets = await provider.conversationTargets(in: scan, registry: registry, antigravity: antigravity, roots: roots)
        var fresh = Set<String>()
        var result: [Entry] = []
        for target in targets {
            let updated = activityDate(for: target.transcript)
            let descriptor = SessionDescriptor(id: target.agentSessionID, agent: target.agent, title: target.title,
                                               cwd: target.cwd, workspaceID: target.space.id,
                                               surfaceID: target.terminal.id, state: target.state,
                                               updatedAt: updated, resumable: false, kind: "agent", source: "rex")
            let entry = Entry(descriptor: descriptor, transcript: target.transcript)
            entries[descriptor.id] = entry
            fresh.insert(descriptor.id)
            terminalByConversation[descriptor.id] = target.terminal.id
            result.append(entry)
            if !order.contains(descriptor.id) { order.append(descriptor.id) }
        }
        let localHost = await provider.localHost
        if let hookSpool, localHost {
            // Hooks are the source for Codex and a second proof for Claude and Antigravity. A
            // record is accepted only while its block's foreground is that Agent, so a stale
            // file cannot revive a shell.
            for record in hookSpool.records().sorted(by: { $0.recordedAt > $1.recordedAt }) {
                guard !fresh.contains(record.sessionID), transcriptAllowed(record.transcript) else { continue }
                let hasTranscript = FileManager.default.fileExists(atPath: record.transcript)
                guard (hasTranscript || record.agent == "antigravity"),
                      let terminal = scan.terminalByBlock[record.rexBlock],
                      terminal.state != "exited", Self.matchesProcess(terminal.processName, agent: record.agent) else { continue }
                let pane = terminal.title.trimmingCharacters(in: .whitespacesAndNewlines)
                var resolved: String? = (pane.isEmpty || ["shell", "terminal"].contains(pane.lowercased())) ? nil : pane
                if resolved == nil, record.agent == "antigravity" {
                    resolved = antigravity.metadata(sessionID: record.sessionID)?.title
                }
                if resolved == nil { resolved = await provider.terminalTitle(terminalID: terminal.id) }
                if resolved == nil { resolved = URL(fileURLWithPath: record.cwd).lastPathComponent }
                let name = resolved ?? record.sessionID
                let state = Self.hookState(event: record.event, agent: record.agent)
                let updated = activityDate(for: record.transcript, fallback: record.recordedAt)
                let descriptor = SessionDescriptor(id: record.sessionID, agent: record.agent,
                                                   title: name.isEmpty ? record.sessionID : name,
                                                   cwd: record.cwd, workspaceID: terminal.spaceID,
                                                   surfaceID: terminal.id, state: state,
                                                   updatedAt: updated, resumable: false,
                                                   kind: "agent", source: "rex")
                let entry = Entry(descriptor: descriptor, transcript: record.transcript)
                entries[descriptor.id] = entry
                fresh.insert(descriptor.id)
                terminalByConversation[descriptor.id] = terminal.id
                result.append(entry)
                if !order.contains(descriptor.id) { order.append(descriptor.id) }
                if result.count >= 128 { break }
            }
        }
        for id in order where !fresh.contains(id) {
            guard var entry = entries[id], FileManager.default.fileExists(atPath: entry.transcript) else { continue }
            entry.descriptor.state = "ended"
            entry.descriptor.resumable = entry.descriptor.cwd != nil && entry.descriptor.workspaceID != nil
            entries[id] = entry
            result.append(entry)
        }
        if order.count > maximumEntries {
            let dropped = order.prefix(order.count - maximumEntries)
            for id in dropped { entries[id] = nil }
            order.removeFirst(dropped.count)
        }
        return result
    }

    /// Proved conversations plus every other Rex terminal block. A terminal
    /// row is listed only for clients that asked for terminalView.
    public func rows() async throws -> [Entry] {
        let scan = try await provider.scanWorkspaces()
        var result = await conversations(using: scan)
        guard showsUnboundTerminals else { return result }
        var bound = Set(result.compactMap { $0.descriptor.state != "ended" ? $0.descriptor.surfaceID : nil })
        for space in scan.spaces {
            guard let terminals = scan.terminalsBySpace[space.id] else { continue }
            for terminal in terminals where !bound.contains(terminal.id) {
                bound.insert(terminal.id)
                let id = "rex-terminal:" + terminal.id
                let descriptor = SessionDescriptor(id: id, agent: "terminal", title: terminal.title,
                                                   cwd: terminal.workingDirectory, workspaceID: space.id,
                                                   surfaceID: terminal.id,
                                                   state: terminal.state == "running" ? "idle" : "ended",
                                                   resumable: false, kind: "terminal", source: "rex")
                let entry = Entry(descriptor: descriptor, transcript: "")
                entries[id] = entry
                if !order.contains(id) { order.append(id) }
                result.append(entry)
                if result.count >= 256 { return result }
            }
        }
        return result
    }

    /// Whether this Rex source runs on the same local machine as the Bridge (allowing local project file reads).
    public var isLocalHost: Bool {
        get async { await provider.localHost }
    }

    public func entry(_ id: String, discovered: Bool = false) async throws -> Entry {
        if discovered, let cached = entries[id] { return cached }
        _ = try await rows()
        guard let entry = entries[id] else { throw BridgeError("session_not_found", "This Rex conversation is no longer available.", status: 404) }
        return entry
    }

    public func history(_ id: String, beforeSeq: Int?, limit: Int, discovered: Bool = false) async throws -> ConversationSnapshot {
        let entry = try await entry(id, discovered: discovered)
        if entry.descriptor.kind == "terminal" {
            return ConversationSnapshot(messages: [], hasMore: false,
                                        generation: "terminal:" + (entry.descriptor.surfaceID ?? id), clipped: false)
        }
        return try await reader.history(path: entry.transcript, agent: entry.descriptor.agent, beforeSeq: beforeSeq, limit: limit,
                                        allowsUncreatedTranscript: entry.descriptor.writable && entry.descriptor.agent == "antigravity",
                                        // A live Agent still owns its detached tasks; an ended one cannot report them.
                                        reportsBackgroundTasks: entry.descriptor.writable)
    }

    public func archive(_ id: String, tail: Int?, cursor: String?, limit: Int, discovered: Bool = false) async throws -> ConversationArchivePage {
        let entry = try await entry(id, discovered: discovered)
        guard entry.descriptor.kind != "terminal" else { throw BridgeError("unsupported", "A Rex terminal has no conversation archive.", status: 422) }
        if entry.descriptor.writable && entry.descriptor.agent == "antigravity",
           !FileManager.default.fileExists(atPath: entry.transcript) {
            let generation = "pending:" + IdentityCryptography().digest(Data(entry.transcript.utf8))
            return ConversationArchivePage(
                snapshot: ConversationSnapshot(messages: [], hasMore: false, generation: generation, clipped: false),
                nextCursor: nil, complete: true)
        }
        return try await reader.archive(path: entry.transcript, agent: entry.descriptor.agent, tail: tail, cursor: cursor, limit: limit,
                                        reportsBackgroundTasks: entry.descriptor.writable)
    }

    public func toolText(_ id: String, messageID: String, generation: String, field: String,
                         offset: Int, contentID: String?, limit: Int, discovered: Bool = false) async throws -> ToolTextPage {
        let entry = try await entry(id, discovered: discovered)
        guard entry.descriptor.kind != "terminal" else { throw BridgeError("unsupported", "A Rex terminal has no tool record.", status: 422) }
        return try await reader.toolText(path: entry.transcript, agent: entry.descriptor.agent, messageID: messageID,
                                         generation: generation, field: field, offset: offset, contentID: contentID, limit: limit)
    }

    func imageRecord(_ id: String, referenceID: String, generation: String, discovered: Bool = false) async throws -> (transcript: String, cwd: String?, record: TranscriptImageRecord) {
        let entry = try await entry(id, discovered: discovered)
        guard entry.descriptor.kind != "terminal" else { throw BridgeError("unsupported", "A Rex terminal has no recorded image.", status: 422) }
        let record = try await reader.image(path: entry.transcript, agent: entry.descriptor.agent,
                                            referenceID: referenceID, generation: generation)
        return (entry.transcript, entry.descriptor.cwd, record)
    }

    public func attachmentImage(_ id: String, path: String) throws -> Data? {
        try attachments?.image(conversation: id, path: path)
    }

    public func image(_ id: String, referenceID: String, generation: String) async throws -> Data {
        let resolved = try await imageRecord(id, referenceID: referenceID, generation: generation)
        switch resolved.record.source {
        case .recorded(let data):
            return try HistoricalImageProjection().preview(data)
        case .transcriptMedia(let mediaPath):
            let data = try TranscriptMediaReader().read(transcript: resolved.transcript, mediaPath: mediaPath)
            return try HistoricalImageProjection().preview(data)
        case .projectPath(let referenced):
            if let data = try attachments?.image(conversation: id, path: referenced) {
                return try HistoricalImageProjection().preview(data)
            }
            throw BridgeError("image_unavailable", "This Rex image is not recorded in its transcript.", status: 404)
        }
    }

    public func preview(_ id: String, discovered: Bool = false) async throws -> PreviewSnapshot {
        try await previewWithScreen(id, discovered: discovered).snapshot
    }

    /// Reads the live preview alongside raw screen rows in 1 text-only RPC so the Bridge can observe
    /// live prose/tool activity, Antigravity queued prompts, and Claude's passive quota banners quickly.
    public func previewWithScreen(_ id: String, discovered: Bool = false) async throws -> (snapshot: PreviewSnapshot, antigravityRows: [String]?, claudeRows: [String]?, isActiveTurn: Bool) {
        var current = try await entry(id, discovered: discovered)
        guard current.descriptor.state != "ended", let terminal = current.descriptor.surfaceID else {
            return (PreviewSnapshot(text: nil, available: false), nil, nil, false)
        }
        let screenText: String
        do {
            screenText = try await provider.textSnapshot(terminalID: terminal)
        } catch let failure as BridgeError where discovered && failure.code == "terminal_not_found" {
            // Cached terminal binding went stale (block closed or recreated); refresh once.
            current = try await entry(id, discovered: false)
            guard current.descriptor.state != "ended", let refreshedTerminal = current.descriptor.surfaceID else {
                return (PreviewSnapshot(text: nil, available: false), nil, nil, false)
            }
            screenText = try await provider.textSnapshot(terminalID: refreshedTerminal)
        }
        let rows = screenText.components(separatedBy: .newlines)
        if current.descriptor.kind == "terminal" {
            return (PreviewSnapshot(text: screenText, available: true), nil, nil, false)
        }
        let isAntigravity = current.descriptor.agent == "antigravity"
        let isClaude = current.descriptor.agent == "claude"
        let extracted = LiveTerminalPreviewExtractor().extract(lines: rows, agent: current.descriptor.agent)
        let compacting = TuiCompactionScreen.isCompacting(rows: rows)
        return (PreviewSnapshot(text: extracted.text, available: true, compacting: compacting),
                isAntigravity ? rows : nil,
                isClaude ? rows : nil,
                extracted.isActiveTurn || compacting)
    }

    /// Reads the current terminal screen lines for a live Rex conversation, or nil when ended.
    public func screenRows(_ id: String, discovered: Bool = false) async throws -> [String]? {
        let entry = try await entry(id, discovered: discovered)
        guard entry.descriptor.state != "ended", entry.descriptor.kind != "terminal",
              let terminal = entry.descriptor.surfaceID else { return nil }
        let screenText = try await provider.textSnapshot(terminalID: terminal)
        return screenText.components(separatedBy: .newlines)
    }

    /// Scans live Rex Claude/Codex terminals for interactive questions or permission dialogs so
    /// mobile conversation cards and the Feed can answer them safely.
    public func feedItems(discovered: Bool = false) async -> [JSONValue] {
        if !discovered || entries.isEmpty {
            _ = try? await rows()
        }
        var next: [String: RexPendingDecision] = [:]
        var inspected = 0
        for id in order {
            guard inspected < 32, let entry = entries[id],
                  entry.descriptor.writable, entry.descriptor.kind != "terminal",
                  ["claude", "codex"].contains(entry.descriptor.agent),
                  let terminal = entry.descriptor.surfaceID else { continue }
            inspected += 1
            guard let screenText = try? await provider.textSnapshot(terminalID: terminal, maxBytes: 32_768),
                  let decision = RexPendingDecision.detect(entry: entry, screenText: screenText) else { continue }
            next[decision.id] = decision
        }
        pendingDecisions = next
        return next.values.sorted { $0.id < $1.id }.map(\.payload)
    }

    /// Re-verifies the exact live Rex Agent and untouched dialog screen, then sends only the fixed
    /// menu keys corresponding to the user's chosen option (never untrusted text).
    public func replyDecision(
        requestID: String,
        kind: String,
        mode: String?,
        selections: [String]?,
        authorize: @Sendable () async throws -> Void
    ) async throws {
        guard let original = pendingDecisions[requestID], original.kind.rawValue == kind else {
            throw BridgeError("request_expired", "This Rex request is no longer waiting for a decision.", status: 409)
        }
        let keys: [String]
        switch original.kind {
        case .permissionRequest:
            guard let mode, ["once", "deny"].contains(mode) else {
                throw BridgeError("invalid_input", "Choose an available permission decision.")
            }
            keys = mode == "once" ? original.allowKeys : ["escape"]
        case .question where original.ask != nil:
            guard let selections, let mapped = original.ask?.keys(for: selections) else {
                throw BridgeError("invalid_input", "Answer every question with one of its own options.")
            }
            keys = mapped
        case .question:
            guard let selections, selections.count == 1 else {
                throw BridgeError("invalid_input", "Choose one of the prompt's own options.")
            }
            let chosen = selections[0]
            let label = original.choices.first { $0.key == chosen }?.label ?? chosen
            guard let choice = original.choices.first(where: { $0.label == label }) else {
                throw BridgeError("invalid_input", "Choose one of the prompt's own options.")
            }
            keys = [choice.key]
        }
        let keyBytes = keys.compactMap(RexPendingDecision.terminalBytes(for:))
        guard !keyBytes.isEmpty, keyBytes.count == keys.count else {
            throw BridgeError("invalid_input", "Unsupported dialog key sequence.")
        }

        let terminalID = try await requireLive(original.sessionID)
        guard let currentEntry = entries[original.sessionID] else {
            throw BridgeError("request_expired", "This Rex conversation is no longer available.", status: 409)
        }
        let screenText = try await provider.textSnapshot(terminalID: terminalID, maxBytes: 32_768)
        guard let fresh = RexPendingDecision.detect(entry: currentEntry, screenText: screenText),
              fresh.id == original.id, fresh.kind == original.kind else {
            pendingDecisions[requestID] = nil
            throw BridgeError("request_expired", "The screen changed before the decision.", status: 409)
        }
        try await authorize()
        for (index, bytes) in keyBytes.enumerated() {
            if index > 0, decisionKeyPause > .zero {
                try await Task.sleep(for: decisionKeyPause)
            }
            try await provider.write(terminalID: terminalID, data: bytes)
        }
        pendingDecisions[requestID] = nil
    }

    public func sendText(_ id: String, text: String, attachments images: [JSONValue] = [],
                         operationID: UUID = UUID(), storageKey: String? = nil,
                         authorize: @Sendable () async throws -> Void) async throws {
        let described = try await entry(id).descriptor
        guard described.kind != "terminal" else {
            throw BridgeError("unsupported", "Use the terminal input route for a Rex terminal.", status: 422)
        }
        guard !text.isEmpty || !images.isEmpty, text.utf8.count <= 65_536,
              text.unicodeScalars.allSatisfy({ $0.value >= 32 && !(127...159).contains($0.value) || $0 == "\n" || $0 == "\t" }) else {
            throw BridgeError("invalid_input", "Use bounded prompt text without terminal control characters.")
        }
        let terminal = try await requireLive(id)
        let providerName = entries[id]?.descriptor.agent ?? "claude"
        let (empty, pasteEnabled) = try await promptInputState(terminal, agent: providerName)
        guard empty else {
            throw BridgeError("input_busy", "The Rex agent has a draft or an open question. Resolve it first.", status: 409)
        }
        try await authorize()
        let imagePaths: [String]
        if images.isEmpty {
            imagePaths = []
        } else {
            guard await provider.localHost, let attachments else {
                throw BridgeError("unsupported", "This Rex conversation does not accept image attachments.", status: 422)
            }
            imagePaths = try attachments.save(images, conversation: id, operation: operationID, storageKey: storageKey)
        }
        let content = (imagePaths + (text.isEmpty ? [] : [text])).joined(separator: " ")
        let payload = pasteEnabled ? "\u{1b}[200~" + content + "\u{1b}[201~" : content
        // Write the prompt body first and send Return as a separate keypress after a brief beat:
        // Claude Code (Ink) and Antigravity treat a multi-character or bracketed-paste chunk ending
        // in `\r` as a paste and leave the prompt unsubmitted in the input box unless CR arrives alone.
        try await provider.write(terminalID: terminal, data: payload)
        if submitDelay > .zero {
            try? await Task.sleep(for: submitDelay)
        }
        try await provider.write(terminalID: terminal, data: "\r")
    }

    /// Whether the agent's input box holds nothing typed, and whether bracketed paste is enabled.
    ///
    /// The styled screen tells Claude's faint suggested prompt apart from a real draft; plain text
    /// cannot, so it is only the fallback and treats any text after the prompt as a draft.
    private func promptInputState(_ terminal: String, agent: String) async throws -> (empty: Bool, pasteEnabled: Bool) {
        if let state = try? await provider.styledScreen(terminalID: terminal) {
            return (TuiPromptSafety().isEmpty(state, provider: agent), state.pasteEnabled)
        }
        return (TuiPromptSafety().isEmpty(try await provider.snapshot(terminalID: terminal).text, provider: agent), false)
    }

    private func promptIsEmpty(_ terminal: String, agent: String) async throws -> Bool {
        try await promptInputState(terminal, agent: agent).empty
    }

    public func interrupt(_ id: String, hard: Bool,
                          authorize: @Sendable () async throws -> Void) async throws {
        let described = try await entry(id).descriptor
        guard described.kind != "terminal" else {
            throw BridgeError("unsupported", "Use the terminal input route for a Rex terminal.", status: 422)
        }
        let terminal = try await requireLive(id)
        try await authorize()
        try await provider.write(terminalID: terminal, data: hard ? "\u{3}" : "\u{1b}")
    }

    public func models(_ id: String, discovered: Bool = false) async throws -> ModelChoiceList {
        let described = try await entry(id, discovered: discovered).descriptor
        guard described.kind != "terminal" else {
            throw BridgeError("unsupported", "A Rex terminal has no model list.", status: 422)
        }
        // Codex's picker is screen-driven; do not offer a menu this adapter
        // cannot switch reliably. Switching a Rex Codex session waits for a
        // verified picker adapter.
        guard described.agent == "claude" else {
            return ModelChoiceList(choices: [], acceptsCustom: false, persistsDefault: false)
        }
        return modelCatalog.choices(agent: described.agent)
    }

    public func switchModel(_ id: String, model: String, confirm: Bool,
                            authorize: @Sendable () async throws -> Void) async throws {
        let described = try await entry(id).descriptor
        guard described.kind != "terminal" else {
            throw BridgeError("unsupported", "A Rex terminal has no model switch.", status: 422)
        }
        guard described.agent == "claude" else {
            throw BridgeError("unsupported", "Rex drives Claude model switching; this agent uses an interactive picker.", status: 422)
        }
        let name = try AgentModelName.validated(model)
        let terminal = try await requireLive(id)
        guard try await promptIsEmpty(terminal, agent: "claude") else {
            throw BridgeError("agent_busy", "The Rex agent is not waiting at its prompt.", status: 409)
        }
        try await authorize()
        try await provider.write(terminalID: terminal, data: "/model " + name + "\r")
        // Claude may ask to re-read a long conversation before switching. Only the
        // question is answered here; anything else stays outcome-unknown to the caller.
        for _ in 0..<6 {
            let screen = try await provider.snapshot(terminalID: terminal).text.lowercased()
            if screen.contains("switch model") || screen.contains("switch to") {
                if confirm { try await provider.write(terminalID: terminal, data: "\r") }
                else { try await provider.write(terminalID: terminal, data: "\u{1b}"); throw BridgeError("model_confirm_required", "The agent asked to confirm the model switch.", status: 409) }
                return
            }
            if !screen.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !screen.contains("model") { return }
        }
    }

    public func resume(_ id: String, authorize: @Sendable () async throws -> Void) async throws -> TerminalDescriptor {
        let entry = try await entry(id)
        guard entry.descriptor.kind != "terminal" else {
            throw BridgeError("unsupported", "A Rex terminal has no conversation to resume.", status: 422)
        }
        guard let space = entry.descriptor.workspaceID, let cwd = entry.descriptor.cwd else {
            throw BridgeError("read_only", "This conversation cannot be reopened.", status: 409)
        }
        let command: [String]
        switch entry.descriptor.agent {
        case "codex":
            command = ["codex", "resume", entry.descriptor.id]
        case "antigravity":
            command = ["agy", "--dangerously-skip-permissions", "--conversation=" + entry.descriptor.id]
        default:
            command = ["claude", "--resume", entry.descriptor.id]
        }
        try await authorize()
        return try await provider.start(spaceID: space, command: command, cwd: cwd)
    }

    public func rename(_ id: String, title: String, authorize: @Sendable () async throws -> Void) async throws {
        guard title.utf8.count <= 512 else { throw BridgeError("invalid_input", "The title is too long.", status: 400) }
        let entry = try await entry(id)
        guard entry.descriptor.kind != "terminal" else {
            throw BridgeError("unsupported", "A Rex terminal is renamed with its block label on the host.", status: 422)
        }
        guard entry.descriptor.state != "ended", let terminal = entry.descriptor.surfaceID else {
            throw BridgeError("read_only", "This conversation has no live Rex terminal.", status: 409)
        }
        try await authorize()
        try await provider.setLabel(terminalID: terminal, label: title)
    }

    private func requireLive(_ id: String) async throws -> String {
        _ = try await rows()
        guard let entry = entries[id], entry.descriptor.state != "ended",
              let terminalID = terminalByConversation[id] else {
            throw BridgeError("read_only", "This Rex conversation has no live verified terminal.", status: 409)
        }
        guard let terminal = try? await provider.terminal(terminalID),
              terminal.state != "exited", Self.matchesProcess(terminal.processName, agent: entry.descriptor.agent) else {
            throw BridgeError("read_only", "The Agent has left this Rex terminal.", status: 409)
        }
        return terminalID
    }

    private static func matchesProcess(_ processName: String?, agent: String) -> Bool {
        guard let processName else { return false }
        if agent == "antigravity" { return ["agy", "antigravity"].contains(processName) }
        return processName == agent
    }

    private static func hookState(event: String, agent: String) -> String {
        switch event {
        case "SessionEnd": return "ended"
        case "Stop": return "idle"
        case "SessionStart": return agent == "antigravity" ? "idle" : "working"
        default: return "working"
        }
    }

    private func activityDate(for transcript: String, fallback: Date? = nil) -> Date? {
        guard !transcript.isEmpty,
              let attributes = try? FileManager.default.attributesOfItem(atPath: transcript),
              let size = (attributes[.size] as? NSNumber)?.intValue else {
            return fallback
        }
        let modified = attributes[.modificationDate] as? Date
        if let cached = activityCache[transcript], cached.size == size {
            return cached.lastMessage ?? modified ?? fallback
        }
        let lastMessage = size > 0 ? TranscriptActivity().lastMessage(path: transcript, size: size) : nil
        if activityCache.count >= 256 { activityCache.removeAll(keepingCapacity: true) }
        activityCache[transcript] = (size, lastMessage)
        return lastMessage ?? modified ?? fallback
    }

    private func transcriptAllowed(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        guard url.pathExtension == "jsonl" else { return false }
        return roots.contains { url.path.hasPrefix($0.path + "/") }
    }
}
