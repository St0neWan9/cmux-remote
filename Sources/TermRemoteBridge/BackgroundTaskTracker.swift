import Foundation
import TermRemoteCore

/// Finds the tasks an agent started in the background and has not finished.
///
/// A background launch returns a task id at once and reports completion later, in a
/// `<task-notification>` block that names the originating tool call. Pairing those two is what makes
/// "still running" knowable: a launch whose id no completion has named is still in flight. The
/// transcript is the only source — the agent exposes no API for it.
///
/// Tasks outlive the turn that started them, so this reads the whole record rather than the newest page.
///
/// Some endings leave no notice: a Monitor that reaches its own timeout, and a task stopped with
/// `TaskStop`. The first is bounded by the deadline its input declares; the second is matched through the
/// task id the launch result reports, which is the id `TaskStop` names.
struct BackgroundTaskTracker {
    /// One detached call, and the moment it can no longer be running when it declares one.
    struct Launch: Sendable, Equatable {
        let task: BackgroundAgentTask
        let deadline: Date?
        func isRunning(at now: Date) -> Bool { deadline.map { now < $0 } ?? true }
    }
    /// A launch a failure notice ended, and when it said so.
    ///
    /// A background agent that dies on an API error is retried under the same task, and the retry writes no
    /// new launch row: the notice is the last thing the conversation says about it. Its own sidecar record
    /// is what keeps changing, so the moment the notice arrived is kept to tell a retry from a stale record.
    struct Settled: Sendable, Equatable {
        let launch: Launch
        let at: Date?
    }
    /// A Monitor without `timeout_ms` uses the tool's default, and none outlives the tool's ceiling.
    static let monitorDefaultTimeout: TimeInterval = 300
    static let monitorMaximumTimeout: TimeInterval = 3_600
    /// Stable task identifier used for an active Claude `/goal` loop tracked from `goal_status` attachments.
    static let claudeGoalTaskID = "claude-goal"

    /// The tools that always detach: the call itself is the task, with no flag to read.
    ///
    /// `Monitor` watches a condition and `Workflow` runs a script; both return a task id at once, so
    /// their input carries no `run_in_background`. Waiting for that flag here would miss them entirely.
    static let alwaysDetached: Set<String> = ["Monitor", "Workflow"]

    /// The tools that detach only when the agent asks them to. A foreground call of either ends with
    /// its own turn, so the flag is what separates a task from ordinary work. `TaskStop` ends a task
    /// rather than starting one, so it is not here.
    static let optionallyDetached: Set<String> = ["Bash", "Agent"]
    func running(in lines: [String], at now: Date) -> [BackgroundAgentTask] {
        launches(in: lines).filter { $0.isRunning(at: now) }.map(\.task)
    }
    /// What the lines read so far established; a later chunk continues from it, so appended records are
    /// scanned once instead of walking the whole conversation again.
    struct State: Sendable {
        var launched: [String: Launch] = [:]
        /// Every launch a failure notice ended, kept in case the agent retried it. Completion notices are final.
        var failed: [String: Settled] = [:]
        /// The task id each launch reported, which is how `TaskStop` names it.
        var toolUseByTaskID: [String: String] = [:]
        /// The same pairing the other way, so a failed launch can name its sidecar record.
        var taskIDByToolUse: [String: String] = [:]
        /// Agent calls without the flag: Claude Code now starts every subagent asynchronously, and only the
        /// launch result ("Async agent launched …") says so. They count once that result arrives.
        var asyncCandidates: [String: Launch] = [:]
        /// Pending Antigravity `invoke_subagent` calls waiting for their paired `GENERIC` creation result.
        var pendingAntigravitySubagents: [(expectedStep: Int?, role: String)] = []
        /// Antigravity subagent conversation IDs launched in this session, and their declared roles.
        var antigravitySubagents: Set<String> = []
        var antigravitySubagentRoles: [String: String] = [:]
        /// Antigravity one-shot timers (`schedule(DurationSeconds: ...)`) that end as soon as they fire.
        var antigravityOneShotTimers: Set<String> = []
    }
    /// Every detached call no completion, stop or notice has ended, with the deadline it declares.
    func launches(in lines: [String]) -> [Launch] {
        var state = State()
        consume(lines, into: &state)
        return state.launched.values.sorted { $0.task.id < $1.task.id }
    }
    /// Folds one chunk of records into `state`; chunks must arrive in record order.
    func consume(_ lines: [String], into state: inout State) {
        for line in lines {
            // Every refresh walks the whole record, so a cheap substring test keeps the JSON parse for
            // the few rows that can carry a signal. Nothing else in a record can start or finish a task.
            guard Self.carriesASignal(line) else { continue }
            guard let data = line.data(using: .utf8), let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            // A request blob replays rows that were already folded in, including a launch whose completion came
            // later in the record; reading it again would revive a finished task. Only records count.
            let recordType = value["type"] as? String
            guard Self.isRecord(recordType) else { continue }
            if recordType == "GENERIC" || recordType == "SYSTEM_MESSAGE" || recordType == "PLANNER_RESPONSE" {
                Self.consumeAntigravity(value, recordType: recordType!, into: &state)
                continue
            }
            if recordType == "attachment", let attachment = value["attachment"] as? [String: Any] {
                Self.consumeClaudeGoalAttachment(attachment, into: &state)
            }
            let stamp = Self.timestamp(value["timestamp"] as? String)
            for call in Self.toolCalls(in: value) {
                guard let id = call["id"] as? String else { continue }
                let input = call["input"] as? [String: Any] ?? [:]
                if call["name"] as? String == "TaskStop" {
                    for taskID in [input["task_id"], input["shell_id"]].compactMap({ $0 as? String }) {
                        if let launch = state.toolUseByTaskID[taskID] {
                            state.launched[launch] = nil; state.failed[launch] = nil
                            state.taskIDByToolUse[launch] = nil
                        }
                    }
                    continue
                }
                let summary = (input["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? (input["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    ?? (call["name"] as? String) ?? ""
                let launch = Launch(task: BackgroundAgentTask(id: id, tool: call["name"] as? String ?? "Task", summary: Self.shorten(summary)),
                                    deadline: call["name"] as? String == "Monitor" ? Self.monitorDeadline(input, launchedAt: stamp) : nil)
                if Self.runsInBackground(call) { state.failed[id] = nil; state.launched[id] = launch }
                else if call["name"] as? String == "Agent" { state.asyncCandidates[id] = launch }
            }
            for (toolUseID, text) in Self.toolResults(in: value) {
                guard let candidate = state.asyncCandidates.removeValue(forKey: toolUseID), text.contains("Async agent launched") else { continue }
                state.launched[toolUseID] = candidate
            }
            for (toolUseID, text) in Self.toolResults(in: value) where state.launched[toolUseID] != nil {
                if let taskID = Self.matches(#"(?:with ID: |Task ID: |Monitor started \(task |agentId: )([A-Za-z0-9_-]+)"#, in: text).first {
                    state.toolUseByTaskID[taskID] = toolUseID
                    state.taskIDByToolUse[toolUseID] = taskID
                }
                // A Workflow's launch result names the run in a line of its own; the call's own input is a script,
                // which reads as nothing like the work it started.
                if var launch = state.launched[toolUseID], let range = text.range(of: "Summary: ") {
                    let line = text[range.upperBound...].prefix { $0 != "\n" }.trimmingCharacters(in: .whitespaces)
                    if !line.isEmpty {
                        launch = Launch(task: BackgroundAgentTask(id: launch.task.id, tool: launch.task.tool, summary: Self.shorten(line)), deadline: launch.deadline)
                        state.launched[toolUseID] = launch
                    }
                }
            }
            // A completion notice names the tool call it finishes. A failure ends it only until the agent
            // retries, so it is kept apart rather than dropped.
            for notice in Self.notices(in: value) {
                // A notice may name the tool call or only the task id the launch reported; both end the same task.
                let key = state.launched[notice.id] != nil ? notice.id : state.toolUseByTaskID[notice.id]
                if let key, let launch = state.launched.removeValue(forKey: key) {
                    if notice.failed { state.failed[key] = Settled(launch: launch, at: stamp) }
                    else { state.failed[key] = nil; state.taskIDByToolUse[key] = nil }
                } else if !notice.failed {
                    state.failed[notice.id] = nil
                }
            }
        }
    }
    /// The record kinds a task signal can come from; request payload copies replay earlier rows.
    private static func isRecord(_ type: String?) -> Bool {
        guard let type else { return false }
        return ["user", "assistant", "queue-operation", "attachment", "GENERIC", "SYSTEM_MESSAGE", "PLANNER_RESPONSE"].contains(type)
    }

    /// Antigravity background tasks & subagents:
    /// - `GENERIC` (status=RUNNING) launches a background task with `task id: <session>/<task-N>`
    /// - `PLANNER_RESPONSE` (`invoke_subagent`) + `GENERIC` (`Created the following subagent: {"conversationId": ...}`)
    ///   launches an Antigravity subagent
    /// - `SYSTEM_MESSAGE` notifies completion (`Task id "..." finished` or `sender=<task-or-subagent-id>`)
    /// - `PLANNER_RESPONSE` (`manage_task` kill / `manage_subagents` kill|kill_all / `send_message` wake) updates state.
    private static func consumeAntigravity(_ value: [String: Any], recordType: String, into state: inout State) {
        switch recordType {
        case "GENERIC":
            guard let content = value["content"] as? String else { return }
            if (value["status"] as? String)?.uppercased() == "RUNNING",
               let fullID = Self.matches(#"Tool is running as a background task with task id:\s*([A-Za-z0-9_./-]+)"#, in: content).first,
               let shortID = Self.antigravityShortTaskID(fullID) {
                let summary = Self.matches(#"Task Description:\s*([^\n]+)"#, in: content).first
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .flatMap { $0.isEmpty ? nil : $0 } ?? shortID
                let lowerSummary = summary.lowercased()
                let isOneShotTimer = lowerSummary.hasPrefix("timer:") || lowerSummary.hasPrefix("timer ")
                let isCron = lowerSummary.hasPrefix("cron:") || lowerSummary.hasPrefix("cron ")
                let tool = (isOneShotTimer || isCron) ? "Timer" : "Bash"
                let launchedAt = Self.timestamp(value["created_at"] as? String)
                    ?? Self.matches(#"Created At:\s*([^\n]+)"#, in: content).first.flatMap(Self.timestamp)
                let deadline = isOneShotTimer ? Self.antigravityTimerDeadline(description: summary, launchedAt: launchedAt) : nil
                let launch = Launch(task: BackgroundAgentTask(id: shortID, tool: tool, summary: Self.shorten(summary)), deadline: deadline)
                state.failed[shortID] = nil
                state.launched[shortID] = launch
                state.toolUseByTaskID[fullID] = shortID
                state.taskIDByToolUse[shortID] = fullID
                if isOneShotTimer {
                    state.antigravityOneShotTimers.insert(shortID)
                } else {
                    state.antigravityOneShotTimers.remove(shortID)
                }
                return
            }
            // Explicit task cancellation or terminal status returned by `manage_task`.
            for rawID in Self.matches(#"Task "([^"]+)" (?:was )?(?:cancelled|canceled|killed|stopped)"#, in: content) {
                Self.clearAntigravityTask(rawID, in: &state)
            }
            if let statusTaskID = Self.matches(#"Task:\s*([A-Za-z0-9_./-]+)\s*\nStatus:\s*(?:COMPLETED|DONE|FAILED|CANCELLED|CANCELED|KILLED|STOPPED|EXITED)\b"#, in: content).first {
                Self.clearAntigravityTask(statusTaskID, in: &state)
            }
            if content.contains("No background tasks are currently running") {
                for key in Array(state.launched.keys) where !state.antigravitySubagents.contains(key) {
                    state.launched[key] = nil
                    state.failed[key] = nil
                    state.taskIDByToolUse[key] = nil
                    state.antigravityOneShotTimers.remove(key)
                }
            }
            if content.contains("Created the following subagent"),
               let rawSubagentID = Self.matches(#""conversationId"\s*:\s*"([0-9a-fA-F-]+)""#, in: content).first {
                let subagentID = rawSubagentID.lowercased()
                guard UUID(uuidString: subagentID) != nil, BackgroundTaskLocator.isValid(subagentID) else { return }
                let stepIndex = (value["step_index"] as? NSNumber)?.intValue
                let role: String
                if let stepIndex, let exact = state.pendingAntigravitySubagents.firstIndex(where: { $0.expectedStep == stepIndex }) {
                    role = state.pendingAntigravitySubagents.remove(at: exact).role
                } else if !state.pendingAntigravitySubagents.isEmpty {
                    role = state.pendingAntigravitySubagents.removeFirst().role
                } else {
                    role = "Subagent"
                }
                state.antigravitySubagents.insert(subagentID)
                state.antigravitySubagentRoles[subagentID] = role
                state.failed[subagentID] = nil
                state.launched[subagentID] = Launch(
                    task: BackgroundAgentTask(id: subagentID, tool: "Agent", summary: Self.shorten(role)),
                    deadline: nil
                )
            }

        case "SYSTEM_MESSAGE":
            guard let content = value["content"] as? String else { return }
            var finishedIDs = Self.matches(#"Task id "([^"]+)" (?:finished|failed|(?:was )?(?:killed|cancelled|canceled|stopped))"#, in: content)
            if finishedIDs.isEmpty, content.contains("finished with result:") {
                finishedIDs = Self.matches(#"sender=([A-Za-z0-9_./-]+)"#, in: content)
            }
            let isStillRunningNotice = content.lowercased().contains("is still running after")
            // A subagent sending a message back to the parent marks it finished/waiting, and a one-shot timer
            // firing its prompt via `sender=<session>/task-N` completes that timer immediately.
            for sender in Self.matches(#"sender=([A-Za-z0-9_./-]+)"#, in: content) {
                let normalized = sender.lowercased()
                if state.antigravitySubagents.contains(normalized) || state.launched[normalized] != nil {
                    finishedIDs.append(normalized)
                } else if !isStillRunningNotice,
                          let shortID = state.toolUseByTaskID[sender] ?? Self.antigravityShortTaskID(sender),
                          state.antigravityOneShotTimers.contains(shortID) {
                    finishedIDs.append(shortID)
                }
            }
            for rawID in finishedIDs {
                Self.clearAntigravityTask(rawID, in: &state)
            }

        case "PLANNER_RESPONSE":
            guard let calls = value["tool_calls"] as? [[String: Any]] else { return }
            let stepIndex = (value["step_index"] as? NSNumber)?.intValue
            for (callIndex, call) in calls.enumerated() {
                let name = call["name"] as? String ?? ""
                let args = call["args"] as? [String: Any] ?? [:]
                switch name {
                case "invoke_subagent":
                    let rawRole = Self.antigravityStringArg(args["Role"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let rawType = Self.antigravityStringArg(args["TypeName"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let role = !rawRole.isEmpty ? rawRole : (!rawType.isEmpty ? rawType : "Subagent")
                    let expectedStep = stepIndex.map { $0 + 1 + callIndex }
                    if state.pendingAntigravitySubagents.count >= 64 {
                        state.pendingAntigravitySubagents.removeFirst()
                    }
                    state.pendingAntigravitySubagents.append((expectedStep: expectedStep, role: role))

                case "send_message":
                    if let recipient = Self.antigravityStringArg(args["Recipient"])?.lowercased(),
                       state.antigravitySubagents.contains(recipient) {
                        let role = state.antigravitySubagentRoles[recipient] ?? "Subagent"
                        state.failed[recipient] = nil
                        state.launched[recipient] = Launch(
                            task: BackgroundAgentTask(id: recipient, tool: "Agent", summary: Self.shorten(role)),
                            deadline: nil
                        )
                    }

                case "manage_subagents":
                    let action = Self.antigravityStringArg(args["Action"])?.lowercased() ?? ""
                    if action == "kill_all" {
                        for id in state.antigravitySubagents {
                            state.launched[id] = nil
                            state.failed[id] = nil
                        }
                    } else if action == "kill" {
                        for rawID in Self.antigravityStringArrayArg(args["ConversationIds"]) {
                            let id = rawID.lowercased()
                            state.launched[id] = nil
                            state.failed[id] = nil
                        }
                    }

                case "manage_task":
                    guard Self.antigravityStringArg(args["Action"])?.lowercased() == "kill",
                          let rawID = Self.antigravityStringArg(args["TaskId"]) else { continue }
                    Self.clearAntigravityTask(rawID, in: &state)

                default:
                    continue
                }
            }

        default:
            break
        }
    }

    private static func clearAntigravityTask(_ rawID: String, in state: inout State) {
        let normalized = rawID.lowercased()
        let key = state.launched[rawID] != nil ? rawID
            : (state.launched[normalized] != nil ? normalized
                : (state.toolUseByTaskID[rawID] ?? Self.antigravityShortTaskID(rawID)))
        guard let key else { return }
        state.launched[key] = nil
        state.failed[key] = nil
        state.taskIDByToolUse[key] = nil
        state.toolUseByTaskID[rawID] = nil
        state.antigravityOneShotTimers.remove(key)
    }

    /// Antigravity encodes tool call arg values in `transcript.jsonl` as JSON strings (e.g. `"\"kill\""`).
    /// Unwraps JSON-encoded strings while preserving plain unquoted strings used in fixtures.
    private static func antigravityStringArg(_ any: Any?) -> String? {
        guard let raw = any as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\""), trimmed.hasSuffix("\""),
           let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(String.self, from: data) {
            return decoded
        }
        return raw
    }

    private static func antigravityStringArrayArg(_ any: Any?) -> [String] {
        if let list = any as? [String] {
            return list.compactMap { Self.antigravityStringArg($0) }
        }
        guard let raw = any as? String else { return [] }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["), trimmed.hasSuffix("]"),
           let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            return decoded
        }
        return []
    }

    /// Parses a one-shot timer duration from `Task Description: Timer: 1m 15s, ...` so even a timer
    /// silently cancelled via `TimerCondition` expires cleanly after its declared window + 30s grace.
    private static func antigravityTimerDeadline(description: String, launchedAt: Date?) -> Date? {
        guard let launchedAt,
              let span = Self.matches(#"(?i)^Timer:\s*([^,\n]+)"#, in: description).first else { return nil }
        guard let regex = try? NSRegularExpression(pattern: #"(\d+)\s*([hms])"#, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(span.startIndex..., in: span)
        var seconds: TimeInterval = 0
        var matched = false
        for match in regex.matches(in: span, range: range) {
            guard match.numberOfRanges == 3,
                  let numRange = Range(match.range(at: 1), in: span),
                  let unitRange = Range(match.range(at: 2), in: span),
                  let amount = Double(span[numRange]) else { continue }
            matched = true
            switch span[unitRange].lowercased() {
            case "h": seconds += amount * 3_600
            case "m": seconds += amount * 60
            case "s": seconds += amount
            default: break
            }
        }
        guard matched else { return nil }
        return launchedAt.addingTimeInterval(min(seconds, 86_400) + 30)
    }

    private static func antigravityShortTaskID(_ raw: String) -> String? {
        let candidate = raw.split(separator: "/").last.map(String.init) ?? raw
        return BackgroundTaskLocator.isValid(candidate) ? candidate : nil
    }
    /// When a Monitor stops on its own: launch time plus its declared timeout, never past the ceiling.
    private static func monitorDeadline(_ input: [String: Any], launchedAt: Date?) -> Date? {
        guard let launchedAt else { return nil }
        let declared = (input["timeout_ms"] as? NSNumber).map { $0.doubleValue / 1000 } ?? monitorDefaultTimeout
        return launchedAt.addingTimeInterval(min(max(declared, 0), monitorMaximumTimeout))
    }
    private static func timestamp(_ text: String?) -> Date? {
        guard let text else { return nil }
        return (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }
    /// Each `tool_result` block on one record, with its text.
    private static func toolResults(in value: [String: Any]) -> [(String, String)] {
        guard let message = value["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] else { return [] }
        return content.compactMap { block in
            guard block["type"] as? String == "tool_result", let id = block["tool_use_id"] as? String else { return nil }
            if let text = block["content"] as? String { return (id, text) }
            let parts = (block["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
            return (id, parts.joined(separator: "\n"))
        }
    }
    /// Tracks Claude Code's active `/goal` loop (`attachment.type == "goal_status"`) so it surfaces
    /// in the running background-tasks bar above the composer and clears once `met == true` or cleared.
    private static func consumeClaudeGoalAttachment(_ attachment: [String: Any], into state: inout State) {
        let kind = attachment["type"] as? String
        if kind == "goal_status" {
            let met = attachment["met"] as? Bool == true
            let cleared = attachment["cleared"] as? Bool == true
                || attachment["cancelled"] as? Bool == true
                || attachment["canceled"] as? Bool == true
            let condition = (attachment["condition"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !met && !cleared && !condition.isEmpty {
                state.failed[claudeGoalTaskID] = nil
                state.launched[claudeGoalTaskID] = Launch(
                    task: BackgroundAgentTask(id: claudeGoalTaskID, tool: "Goal", summary: shorten(condition)),
                    deadline: nil
                )
            } else {
                state.launched[claudeGoalTaskID] = nil
                state.failed[claudeGoalTaskID] = nil
            }
            return
        }
        if kind == "goal_cleared" || kind == "goal_met" {
            state.launched[claudeGoalTaskID] = nil
            state.failed[claudeGoalTaskID] = nil
            return
        }
        if kind == "queued_command", let prompt = attachment["prompt"] as? String {
            let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "Goal cleared" || trimmed.hasPrefix("Goal cleared:") {
                state.launched[claudeGoalTaskID] = nil
                state.failed[claudeGoalTaskID] = nil
            }
        }
    }

    /// Reads the latest full `/goal` condition text from a Claude transcript for the task detail sheet.
    static func latestClaudeGoalText(inTranscript path: String) -> (condition: String, active: Bool)? {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd(), end > 0 else { return nil }
        let maxBytes: UInt64 = 16 * 1_048_576
        let start = end > maxBytes ? end - maxBytes : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return nil }
        var text = String(decoding: data, as: UTF8.self)
        if start > 0, let nl = text.firstIndex(of: "\n") { text = String(text[text.index(after: nl)...]) }
        var latest: (condition: String, active: Bool)?
        for line in text.split(separator: "\n") where line.contains("goal_status") || line.contains("goal_cleared") || line.contains("goal_met") || line.contains("Goal cleared") {
            guard let raw = String(line).data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
                  obj["type"] as? String == "attachment",
                  let att = obj["attachment"] as? [String: Any] else { continue }
            let kind = att["type"] as? String
            if kind == "goal_status" {
                let met = att["met"] as? Bool == true
                let cleared = att["cleared"] as? Bool == true || att["cancelled"] as? Bool == true || att["canceled"] as? Bool == true
                let condition = (att["condition"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !condition.isEmpty {
                    latest = (condition, !met && !cleared)
                } else if let prev = latest {
                    latest = (prev.condition, false)
                }
            } else if kind == "goal_cleared" || kind == "goal_met" {
                if let prev = latest { latest = (prev.condition, false) }
            }
        }
        return latest
    }

    /// Whether a row can carry either signal: a detached call, or a notice that finishes one.
    ///
    /// A tool that always detaches says so by name rather than by a flag, so its name is part of the test.
    private static func carriesASignal(_ line: String) -> Bool {
        if line.contains("task-notification") || line.contains("run_in_background") || line.contains("\"TaskStop\"") || line.contains("\"Agent\"") { return true }
        if line.contains("\"goal_status\"") || line.contains("\"goal_cleared\"") || line.contains("\"goal_met\"") || line.contains("Goal cleared") { return true }
        // A launch result reports the task id that a later `TaskStop` names.
        if line.contains("running in background with ID") || line.contains("Monitor started (task") || line.contains("agentId:") { return true }
        // A Workflow's launch result says "Workflow launched in background. Task ID: …"; the row names no tool, so
        // the signal has to be read from the sentence itself.
        if line.contains("launched in background") || line.contains("Task ID:") { return true }
        // Antigravity background tasks & subagents launch on GENERIC / invoke_subagent, finish via SYSTEM_MESSAGE,
        // or update via manage_task / manage_subagents / send_message.
        if line.contains("Tool is running as a background task") || line.contains("Task id \\\"") || line.contains("finished with result:")
            || line.contains("\"manage_task\"") || line.contains("\"invoke_subagent\"")
            || line.contains("Created the following subagent") || line.contains("\"manage_subagents\"")
            || line.contains("\"send_message\"") || line.contains("sender=")
            || line.contains("cancelled") || line.contains("canceled")
            || line.contains("No background tasks are currently running")
            || line.contains("Status: ") { return true }
        return alwaysDetached.contains { line.contains("\"" + $0 + "\"") }
    }
    /// Every `tool_use` block on one transcript record.
    private static func toolCalls(in value: [String: Any]) -> [[String: Any]] {
        guard let message = value["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] else { return [] }
        return content.filter { $0["type"] as? String == "tool_use" }
    }
    /// Whether one tool call detached.
    private static func runsInBackground(_ call: [String: Any]) -> Bool {
        guard let name = call["name"] as? String else { return false }
        if alwaysDetached.contains(name) { return true }
        guard optionallyDetached.contains(name) else { return false }
        let input = call["input"] as? [String: Any] ?? [:]
        return input["run_in_background"] as? Bool == true || input["runInBackground"] as? Bool == true
    }
    /// The tool-call ids a `<task-notification>` block finishes, and whether it ended in failure.
    ///
    /// The block reaches the record in more than one shape: a queue row's own `content`, an
    /// `attachment`'s `prompt`, and a `tool_result`'s content inside a user message. All are searched so
    /// a finished task is never left looking like it is still running.
    private static func notices(in value: [String: Any]) -> [(id: String, failed: Bool)] {
        Self.noticeTexts(in: value).flatMap { text -> [(id: String, failed: Bool)] in
            guard text.contains("<task-notification>") else { return [] }
            let failed = text.contains("<status>failed</status>")
            // A notice names the tool call when it has one. Notice that only names the task ids are still
            // paired: the launch result printed the same id, so it resolves through the task-id map.
            return Self.matches(#"<tool-use-id>([^<]+)</tool-use-id>"#, in: text).map { (id: $0, failed: failed) }
                + Self.matches(#"<task-id>([^<]+)</task-id>"#, in: text).map { (id: $0, failed: failed) }
        }
    }
    /// Every string on one record that could carry a completion notice.
    private static func noticeTexts(in value: [String: Any]) -> [String] {
        var texts: [String] = []
        func collect(_ any: Any?) {
            switch any {
            case let text as String: texts.append(text)
            case let items as [[String: Any]]: for item in items { collect(item["content"]); collect(item["text"]) }
            case let object as [String: Any]: collect(object["content"]); collect(object["text"]); collect(object["prompt"])
            default: break
            }
        }
        collect(value["content"])
        collect(value["attachment"])
        collect(value["message"])
        return texts
    }
    /// The capture groups of every match of `pattern` in `text`.
    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1, let captured = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[captured])
        }
    }
    /// The first line of a command, bounded, so a long script does not become the label.
    private static func shorten(_ text: String) -> String {
        let first = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? text
        return first.count <= 120 ? first : String(first.prefix(117)) + "…"
    }
}
