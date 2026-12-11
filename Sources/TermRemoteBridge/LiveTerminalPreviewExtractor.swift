import Foundation
import CmuxAgentChat

/// Extracts the live in-progress preview from rendered terminal screen rows for the mobile
/// conversation view:
/// - Streaming agent prose (excluding raw `ToolName(...)` invocations such as `Bash(...)` scripts).
/// - High-level non-tool status rows that do not emit a live transcript card until completion
///   (such as Claude's blinking `Advising using ...` row).
///
/// Always strictly gated on an active turn indicator so idle screens return `nil` and
/// committed transcript history remains the sole durable source of truth.
public struct LiveTerminalPreviewExtractor: Sendable {
    public struct Result: Sendable, Equatable {
        public let text: String?
        /// True when the terminal screen currently shows an active turn (spinner / cancel hint),
        /// even when no previewable prose is currently on screen.
        public let isActiveTurn: Bool

        public init(text: String?, isActiveTurn: Bool) {
            self.text = text
            self.isActiveTurn = isActiveTurn
        }
    }

    private static let maxStatusChars = 160

    public init() {}

    public func extract(lines: [String], agent: String) -> Result {
        if agent == "antigravity" {
            return extractAntigravity(lines: lines)
        }
        return extractAgentChat(lines: lines, agentKind: ChatAgentKind(source: agent))
    }

    // MARK: - Antigravity

    private func extractAntigravity(lines: [String]) -> Result {
        let rows = lines.map(Self.trimTrailing)
        guard AntigravityProseScreenExtractor.statusLineIndex(in: rows) != nil else {
            return Result(text: nil, isActiveTurn: false)
        }
        let prose = AntigravityProseScreenExtractor().extract(lines: lines)
        return Result(text: prose, isActiveTurn: true)
    }

    // MARK: - Claude / Codex

    private func extractAgentChat(lines: [String], agentKind: ChatAgentKind) -> Result {
        let rows = lines.map(Self.trimTrailing)
        // Check for a single-line active status summary right above the working spinner FIRST
        // (e.g. `⏺ Running 1 shell command…` / `⏺ Advising using Fable 5.2` and their blink-off
        // 2-space frames). Checking before `AgentChatProseScreenExtractor` prevents a blink-off
        // frame from walking upward into an earlier committed `⏺` paragraph or hitting `⎿` and
        // flickering to `nil`.
        if let anchor = Self.agentChatActiveAnchor(in: rows),
           let status = extractAgentChatLiveStatus(rows: rows, anchor: anchor) {
            return Result(text: status, isActiveTurn: true)
        }
        if let prose = AgentChatProseScreenExtractor().extract(lines: lines, agentKind: agentKind) {
            // When Claude renders `⏺ Bash(...)` (or any other tool invocation) before `⎿` appears,
            // the prose extractor matches `⏺` and captures raw shell/tool code. Keep `isActiveTurn`
            // true for fast transcript polling, but never dump raw tool commands into live preview.
            if Self.isRawToolInvocation(prose) {
                return Result(text: nil, isActiveTurn: true)
            }
            let cleaned = Self.strippingTerminalHints(prose)
            return Result(text: cleaned, isActiveTurn: true)
        }
        let isActive = Self.agentChatActiveAnchor(in: rows) != nil
        return Result(text: nil, isActiveTurn: isActive)
    }

    /// Extracts a high-level active status row directly above Claude/Codex's working spinner
    /// (e.g. `⏺ Advising using Fable 5.2`, `⏺ Running 1 shell command…`, or their blink-off
    /// 2-space frames), strictly above the mode footer so background rosters never leak.
    private func extractAgentChatLiveStatus(rows: [String], anchor: Int) -> String? {
        guard anchor > 0 else { return nil }
        let lowerBound = max(0, anchor - 12)
        var index = anchor - 1

        while index >= lowerBound {
            let row = rows[index]
            let trimmed = row.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index -= 1
                continue
            }
            if Self.isAgentChatChrome(row) {
                index -= 1
                continue
            }
            if let status = Self.activeNonToolStatusLine(rows: rows, index: index, trimmed: trimmed) {
                return status
            }
            // Any other row (raw tool call, `⎿` output, user prompt, committed block) stops the search.
            return nil
        }
        return nil
    }

    /// Matches high-level single-line active status rows such as `⏺ Advising using Fable 5.2`,
    /// `⏺ Running 1 shell command…`, `⏺ Reading 3 files…`, and their blink-off frames where
    /// Claude replaces `⏺ ` with two leading spaces (`"  "`).
    ///
    /// For blink-off (`"  "`) rows, requires the line immediately above to be blank, chrome, or
    /// a block boundary so a wrapped continuation line of a real `⏺` prose paragraph never matches.
    private static func activeNonToolStatusLine(rows: [String], index: Int, trimmed: String) -> String? {
        let row = rows[index]
        guard let first = trimmed.first else { return nil }
        let bodyRaw: String
        if first == "●" || first == "⏺" || first == "•" {
            bodyRaw = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
        } else if row.hasPrefix("  "), !row.hasPrefix("   "),
                  !trimmed.hasPrefix("⎿"), !isBackgroundRoster(trimmed),
                  Self.isStandaloneAbove(rows: rows, index: index) {
            bodyRaw = trimmed
        } else {
            return nil
        }
        let body = bodyRaw.trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty, !body.contains("(") else { return nil }
        let lower = body.lowercased()

        // Always-matched status rows (even without trailing ellipsis, e.g. `Advising using Fable 5.2`).
        for prefix in bareStatusPrefixes where lower.hasPrefix(prefix) {
            let remainder = lower.dropFirst(prefix.count)
            if remainder.isEmpty || remainder.first == " " || remainder.first == "…" || remainder.first == "." {
                return body.count > maxStatusChars ? String(body.prefix(maxStatusChars - 1)) + "…" : body
            }
        }
        // Collapsed active activity summaries carrying a trailing ellipsis (`Running 1 shell command…`,
        // `Reading 3 files…`, `Searching for …`, `Waiting for 2 background agents…`, etc.).
        if body.hasSuffix("…") || body.hasSuffix("...") {
            for prefix in ellipsisStatusPrefixes where lower.hasPrefix(prefix) {
                let remainder = lower.dropFirst(prefix.count)
                if remainder.isEmpty || remainder.first == " " || remainder.first == "…" || remainder.first == "." {
                    return body.count > maxStatusChars ? String(body.prefix(maxStatusChars - 1)) + "…" : body
                }
            }
        }
        return nil
    }

    private static func isStandaloneAbove(rows: [String], index: Int) -> Bool {
        guard index > 0 else { return true }
        let prev = rows[index - 1].trimmingCharacters(in: .whitespaces)
        if prev.isEmpty { return true }
        if isAgentChatChrome(rows[index - 1]) { return true }
        guard let first = prev.first else { return true }
        // Never treat a `⏺` line immediately above as a boundary — a 2-space indented row right
        // under `⏺ ...` is a wrapped continuation of that prose paragraph, not a blink-off status row.
        return ["⎿", "❯", ">"].contains(first)
    }

    /// Returns true when extracted text begins with a Claude/Codex tool invocation header
    /// (`Bash(...)`, `Read(...)`, `Edit(...)`, `mcp__...(...)`, etc.) rather than agent prose.
    private static func isRawToolInvocation(_ prose: String) -> Bool {
        let firstLine = prose.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? prose
        let trimmed = firstLine.trimmingCharacters(in: .whitespaces)
        guard let open = trimmed.firstIndex(of: "("), open > trimmed.startIndex else { return false }
        let name = String(trimmed[..<open]).trimmingCharacters(in: .whitespaces).lowercased()
        return knownToolNames.contains(name) || name.hasPrefix("mcp__")
    }

    /// Removes trailing TUI keybinding hint lines (such as `(ctrl+b to run in background)`).
    private static func strippingTerminalHints(_ text: String) -> String? {
        let kept = text
            .components(separatedBy: .newlines)
            .filter { !isTerminalHintLine($0) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return kept.isEmpty ? nil : kept
    }

    private static func isTerminalHintLine(_ row: String) -> Bool {
        let lower = row.trimmingCharacters(in: .whitespaces).lowercased()
        return lower == "(ctrl+b to run in background)"
            || lower == "(ctrl+o to expand)"
            || lower == "(ctrl+o to collapse)"
            || lower.contains("ctrl+b to run in background")
    }

    /// Mirrors `AgentChatProseScreenExtractor.statusLineIndex` for detecting an active Claude/Codex turn
    /// while clipping anything below the persistent mode footer (background agent roster).
    private static func agentChatActiveAnchor(in rows: [String]) -> Int? {
        let footer = rows.lastIndex(where: isModeFooterLine).flatMap { bar in
            hasComposerPrompt(above: bar, in: rows) ? bar : nil
        }
        let slice = Array(rows.prefix(footer ?? rows.count))
        let nonEmpty = slice.indices.filter { !slice[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        let window = Set(nonEmpty.suffix(36))

        for index in stride(from: slice.count - 1, through: 0, by: -1) where window.contains(index) {
            if isTimerOrGerundWorkingLine(slice[index]) { return index }
        }
        for index in stride(from: slice.count - 1, through: 0, by: -1) where window.contains(index) {
            let lower = slice[index].lowercased()
            if (lower.contains("esc to interrupt") || lower.contains("esc to cancel")) && !isModeFooterLine(slice[index]) {
                return index
            }
        }
        return nil
    }

    private static func hasComposerPrompt(above bar: Int, in rows: [String]) -> Bool {
        let lowerBound = max(0, bar - 24)
        var index = bar - 1
        while index >= lowerBound {
            let trimmed = rows[index].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("❯") { return true }
            if let first = trimmed.first, ["⏺", "●", "⎿"].contains(first) { return false }
            index -= 1
        }
        return false
    }

    private static func isModeFooterLine(_ row: String) -> Bool {
        let lower = row.lowercased()
        return lower.contains("shift+tab") || lower.contains("for agents")
            || lower.contains("auto mode") || lower.contains("⏵⏵")
            || lower.contains("↓ to manage")
            || (lower.contains("background task") && lower.contains("·"))
            || (lower.contains("background agent") && lower.contains("·"))
    }

    private static func isBackgroundRoster(_ trimmed: String) -> Bool {
        guard let first = trimmed.first else { return false }
        return first == "◯" || first == "○"
    }

    private static func isTimerOrGerundWorkingLine(_ row: String) -> Bool {
        let trimmed = row.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !isBackgroundRoster(trimmed), !isModeFooterLine(trimmed) else { return false }
        guard let first = trimmed.first else { return false }
        if spinnerLeadGlyphs.contains(first) && trimmed.contains("…") { return true }
        // Claude's 6-frame spinner starts with middle dot `· ` (e.g. `· Advising…`), before the timer appears.
        if first == "·", trimmed.hasPrefix("· "), trimmed.contains("…") {
            let rest = trimmed.dropFirst(2)
            if !rest.contains("·") { return true }
        }
        let lower = trimmed.lowercased()
        let hasSpinner = trimmed.contains(where: { spinnerGlyphs.contains($0) })
        let hasThroughput = lower.contains("token") || trimmed.contains("↓") || trimmed.contains("↑")
        guard hasSpinner || hasThroughput else { return false }
        return trimmed.contains("(") && (lower.contains("s)") || lower.contains("s ") || lower.contains("s·") || lower.contains("token"))
    }

    private static func isAgentChatChrome(_ row: String) -> Bool {
        if isTerminalHintLine(row) { return true }
        let trimmed = row.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("◎ /goal") || trimmed.contains("◎ /goal active") { return true }
        guard let first = trimmed.first else { return false }
        if boxDrawingGlyphs.contains(first) || chromeLeadingGlyphs.contains(first) { return true }
        if trimmed.contains("⎇") { return true }
        return AntigravityProseScreenExtractor.isPastedPath(trimmed)
    }

    private static func trimTrailing(_ row: String) -> String {
        var scalars = Array(row.unicodeScalars)
        while let last = scalars.last, last == " " || last == "\t" { scalars.removeLast() }
        return String(String.UnicodeScalarView(scalars))
    }

    /// High-level status rows matched with or without a trailing ellipsis.
    private static let bareStatusPrefixes: [String] = [
        "advising", "consulting",
    ]

    /// Collapsed Claude Code activity summaries (always end with `…` / `...` and carry no `(` raw args).
    private static let ellipsisStatusPrefixes: [String] = [
        "running", "reading", "searching", "exploring", "editing", "writing",
        "thinking", "waiting", "compacting", "checking", "fetching", "building",
        "testing", "analyzing", "planning", "updating", "loading", "listing",
        "spawning", "delegating", "reviewing",
    ]

    private static let knownToolNames: Set<String> = [
        "bash", "read", "edit", "write", "multiedit", "grep", "glob", "agent", "task",
        "webfetch", "websearch", "notebookedit", "skill", "toolsearch", "todowrite",
        "askuserquestion", "enterplanmode", "exitplanmode", "croncreate", "crondelete",
        "running",
    ]

    private static let spinnerGlyphs: Set<Character> = [
        "✢", "✶", "✻", "✽", "✳", "·", "∗", "⟢", "✦", "✧", "◐", "◓", "◑", "◒",
    ]

    private static let spinnerLeadGlyphs: Set<Character> = [
        "✢", "✶", "✻", "✽", "✳", "∗", "⟢", "✦", "✧", "◐", "◓", "◑", "◒",
    ]

    private static let boxDrawingGlyphs: Set<Character> = [
        "╭", "╮", "╰", "╯", "┌", "┐", "└", "┘", "─", "━", "═", "├", "┤", "┬", "┴", "┼", "│", "┃",
    ]

    private static let chromeLeadingGlyphs: Set<Character> = ["✔", "✖", "⚠"]
}
