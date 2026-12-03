import Foundation
import Observation
import TermRemoteCore
import TermRemoteClient
import TermRemoteGhostty

/// Polls the current conversation's terminal screen, replays VT frames through `libghostty-vt`,
/// and dispatches ordered virtual keyboard / IME inputs back to the Bridge.
@MainActor @Observable
final class ConversationTerminalMirrorModel {
    private struct QueuedInput {
        let text: String
        let coalescible: Bool
    }

    private struct CachedSnapshot {
        let columns: Int
        let rows: Int
        let vt: Data?
        let text: String
    }

    let session: SessionDescriptor
    let client: RemoteClient
    private let engine: GhosttyTerminalEngine?
    private(set) var frame: GhosttyTerminalFrame?
    private(set) var frameRevision = 0
    private(set) var loading = true
    private(set) var error: String?
    private(set) var allowsInput: Bool
    private(set) var sendingCount = 0
    private(set) var localEcho = GhosttyLocalEchoState()

    private var lastRemoteRevision: String?
    private var lastRuntimeEpoch: String?
    private var lastSnapshot: CachedSnapshot?
    private var useLegacyMirrorRoute = false
    private var legacyColorReplayUnsupported = false
    private var inputQueue: [QueuedInput] = []
    private var inputTask: Task<Void, Never>?
    private var fastFollowTicks = 0
    private var lastSendCompletedUptimeNs: UInt64 = 0

    var terminalID: String { session.surfaceID ?? "" }
    var workspaceID: String { session.workspaceID ?? "" }
    var isSending: Bool { sendingCount > 0 }
    var predictedText: String { localEcho.predictedText }
    var pendingBackspaces: Int { localEcho.pendingBackspaces }

    init(session: SessionDescriptor, client: RemoteClient, theme: GhosttyTerminalTheme = .defaultTheme) {
        self.session = session
        self.client = client
        self.allowsInput = client.allows(.terminalInput) && session.writable
        self.engine = try? GhosttyTerminalEngine(columns: 100, rows: 32, theme: theme)
    }

    /// Applies a new light/dark terminal color theme immediately without waiting for the next poll.
    func applyTheme(_ theme: GhosttyTerminalTheme) {
        guard let engine else { return }
        _ = engine.setTheme(theme)
        if let lastSnapshot {
            let resolvedCols = lastSnapshot.columns > 0 ? lastSnapshot.columns : (frame?.columns ?? 100)
            let resolvedRows = lastSnapshot.rows > 0 ? lastSnapshot.rows : (frame?.rows ?? 32)
            frame = engine.loadSnapshot(columns: resolvedCols, rows: resolvedRows, vt: lastSnapshot.vt, fallbackText: lastSnapshot.text)
            frameRevision &+= 1
        }
    }

    /// Bounded adaptive polling loop; stops cleanly when the caller cancels its task.
    func runPolling() async {
        guard !terminalID.isEmpty else {
            loading = false
            error = String(localized: "mirror.unavailable")
            return
        }
        var quietTicks = 0
        while !Task.isCancelled {
            let changed = await fetchOnce()
            if changed || fastFollowTicks > 0 {
                if fastFollowTicks > 0 { fastFollowTicks -= 1 }
                quietTicks = 0
            } else {
                quietTicks = min(quietTicks + 1, 6)
            }
            let delay: Duration
            if changed || fastFollowTicks > 0 {
                delay = .milliseconds(100)
            } else if quietTicks <= 2 {
                delay = .milliseconds(280)
            } else if quietTicks <= 4 {
                delay = .milliseconds(600)
            } else {
                delay = .milliseconds(1000)
            }
            do { try await Task.sleep(for: delay) } catch { return }
        }
    }

    /// Forces an immediate snapshot read (e.g., manual refresh or link recovery).
    func refreshNow() async {
        lastRemoteRevision = nil
        _ = await fetchOnce()
    }

    /// Cancels any pending input worker when leaving mirror mode or backgrounding.
    func stop() {
        inputTask?.cancel()
        inputTask = nil
        inputQueue.removeAll()
        sendingCount = 0
        localEcho.clear()
    }

    /// Encodes a physical PC keyboard key press via `libghostty-vt` and queues it for delivery.
    func sendVirtualKey(_ key: GhosttyVirtualKey, modifiers: GhosttyKeyModifiers = []) {
        guard allowsInput, !terminalID.isEmpty else { return }
        if key == .backspace && modifiers.isEmpty {
            localEcho.predictBackspace(currentFrame: frame)
        } else if modifiers.isEmpty || modifiers == .shift,
                  let ch = modifiers.contains(.shift) ? (key.shiftedCharacter ?? key.unshiftedCharacter) : key.unshiftedCharacter {
            localEcho.predictInsert(String(ch), currentFrame: frame)
        } else {
            localEcho.clear()
        }
        let encoded: String?
        if let engine, let bytes = engine.encodeKey(key, modifiers: modifiers) {
            encoded = String(decoding: bytes, as: UTF8.self)
        } else {
            encoded = Self.fallbackEncode(key: key, modifiers: modifiers)
        }
        guard let text = encoded, !text.isEmpty else { return }
        enqueue(text, coalescible: false)
    }

    /// Sends committed IME text (including Chinese, emoji, English, or modified single ASCII characters).
    func sendCommittedText(_ text: String, modifiers: GhosttyKeyModifiers = []) {
        guard allowsInput, !terminalID.isEmpty, !text.isEmpty else { return }
        if !modifiers.isEmpty, text.count == 1, let first = text.first,
           let mapped = GhosttyVirtualKey.fromASCII(first) {
            var effective = modifiers
            if mapped.shifted { effective.insert(.shift) }
            sendVirtualKey(mapped.key, modifiers: effective)
            return
        }
        // Normalize newlines from IME to carriage return so terminals submit cleanly.
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
        let isPlainPrintable = modifiers.isEmpty
            && !normalized.contains("\r")
            && !normalized.contains("\u{7f}")
            && !normalized.contains("\u{1b}")
        if isPlainPrintable {
            localEcho.predictInsert(normalized, currentFrame: frame)
        } else {
            localEcho.clear()
        }
        enqueue(normalized, coalescible: isPlainPrintable)
    }

    /// Encodes clipboard text respecting the terminal's bracketed-paste mode and queues it.
    func pasteText(_ text: String) {
        guard allowsInput, !terminalID.isEmpty, !text.isEmpty else { return }
        localEcho.clear()
        if let engine, let encoded = engine.encodePaste(text), !encoded.isEmpty {
            enqueue(String(decoding: encoded, as: UTF8.self), coalescible: false)
        } else {
            let safe = text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
            enqueue(safe, coalescible: false)
        }
    }

    private func enqueue(_ text: String, coalescible: Bool) {
        guard inputQueue.count < 128 else { return }
        if coalescible, let last = inputQueue.last, last.coalescible, last.text.utf8.count + text.utf8.count <= 256 {
            inputQueue[inputQueue.count - 1] = QueuedInput(text: last.text + text, coalescible: true)
        } else {
            inputQueue.append(QueuedInput(text: text, coalescible: coalescible))
        }
        if inputTask == nil {
            inputTask = Task { [weak self] in
                await self?.drainInputQueue()
            }
        }
    }

    private func drainInputQueue() async {
        defer { inputTask = nil }
        while !Task.isCancelled, !inputQueue.isEmpty {
            let next = inputQueue.removeFirst()
            sendingCount += 1
            defer { sendingCount = max(0, sendingCount - 1) }
            do {
                if useLegacyMirrorRoute {
                    guard !workspaceID.isEmpty, let epoch = lastRuntimeEpoch, !epoch.isEmpty else {
                        throw BridgeError("stale_binding", "The remote terminal runtime is not ready.", status: 409)
                    }
                    _ = try await client.post(
                        "/v1/workspaces/\(workspaceID)/terminals/\(terminalID)/input",
                        body: MirrorInputRequest(runtimeEpoch: epoch, text: next.text, operationID: UUID()),
                        as: MutationReceipt.self
                    )
                } else {
                    _ = try await client.post(
                        "/v3/terminals/\(terminalID)/input",
                        body: TerminalInputRequest(text: next.text, submit: false, operationID: UUID()),
                        as: MutationReceipt.self
                    )
                }
                error = nil
                fastFollowTicks = 4
                let nowNs = DispatchTime.now().uptimeNanoseconds
                lastSendCompletedUptimeNs = nowNs
                localEcho.markInputDispatched(nowNs: nowNs)
            } catch {
                if !Task.isCancelled {
                    self.error = ErrorPresentation().message(error)
                }
                // Stop draining queued keys if a write fails so subsequent keys do not land out of context.
                inputQueue.removeAll()
                localEcho.clear()
                return
            }
        }
        if !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(20))
            if !Task.isCancelled { _ = await fetchOnce() }
        }
    }

    @discardableResult
    private func fetchOnce() async -> Bool {
        guard !terminalID.isEmpty else { return false }
        let fetchStartedNs = DispatchTime.now().uptimeNanoseconds
        let changed = await fetchSnapshotBody()
        let hasPending = !inputQueue.isEmpty || sendingCount > 0
        localEcho.reconcile(
            with: frame,
            frameChanged: changed,
            hasPendingInput: hasPending,
            fetchedAfterLastSend: fetchStartedNs >= lastSendCompletedUptimeNs
        )
        return changed
    }

    private func fetchSnapshotBody() async -> Bool {
        do {
            if !useLegacyMirrorRoute {
                do {
                    var query = ["view": "vt"]
                    if let rev = lastRemoteRevision, !rev.isEmpty, frame != nil {
                        query["since"] = rev
                    }
                    let snapshot = try await client.get("/v3/terminals/\(terminalID)/screen", query: query, as: TerminalSnapshot.self)
                    setLoading(false)
                    setError(nil)
                    setAllowsInput(client.allows(.terminalInput) && session.writable)
                    // Unchanged fast-path response: Bridge omits the VT payload when revision matches `since`.
                    if let lastRemoteRevision, !snapshot.revision.isEmpty, lastRemoteRevision == snapshot.revision, frame != nil {
                        return false
                    }
                    // Older Mac Bridges (< 0.1.19) returned monochrome plain text on /v3/screen while still
                    // serving full colored VT replay on /v1/workspaces/.../replay. Upgrade automatically once.
                    if (snapshot.vt == nil || snapshot.vt?.isEmpty == true),
                       !workspaceID.isEmpty,
                       !legacyColorReplayUnsupported {
                        if let legacy = try? await client.get(
                            "/v1/workspaces/\(workspaceID)/terminals/\(terminalID)/replay",
                            as: MirrorTerminalSnapshot.self
                        ), !legacy.bytes.isEmpty {
                            useLegacyMirrorRoute = true
                            lastRuntimeEpoch = legacy.runtimeEpoch
                            setAllowsInput(legacy.allowsInput && client.allows(.terminalInput) && session.writable)
                            let revision = legacy.runtimeEpoch + ":" + String(legacy.bytes.hashValue) + ":" + String(legacy.bytes.count)
                            return applySnapshot(columns: legacy.columns, rows: legacy.rows, vt: legacy.bytes, text: snapshot.text, revision: revision)
                        } else {
                            legacyColorReplayUnsupported = true
                        }
                    }
                    return applySnapshot(columns: snapshot.columns, rows: snapshot.rows, vt: snapshot.vt, text: snapshot.text, revision: snapshot.revision)
                } catch let bridgeError as BridgeError where Self.shouldFallbackToLegacy(bridgeError) && !workspaceID.isEmpty {
                    useLegacyMirrorRoute = true
                }
            }
            let legacy = try await client.get("/v1/workspaces/\(workspaceID)/terminals/\(terminalID)/replay", as: MirrorTerminalSnapshot.self)
            setLoading(false)
            setError(nil)
            lastRuntimeEpoch = legacy.runtimeEpoch
            setAllowsInput(legacy.allowsInput && client.allows(.terminalInput) && session.writable)
            let revision = legacy.runtimeEpoch + ":" + String(legacy.bytes.hashValue) + ":" + String(legacy.bytes.count)
            return applySnapshot(columns: legacy.columns, rows: legacy.rows, vt: legacy.bytes, text: "", revision: revision)
        } catch {
            if !Task.isCancelled {
                setLoading(false)
                if !ErrorPresentation().isConnectivity(error) {
                    setError(ErrorPresentation().message(error))
                }
            }
            return false
        }
    }

    private func setLoading(_ value: Bool) {
        if loading != value { loading = value }
    }

    private func setError(_ value: String?) {
        if error != value { error = value }
    }

    private func setAllowsInput(_ value: Bool) {
        if allowsInput != value { allowsInput = value }
    }

    private func applySnapshot(columns: Int, rows: Int, vt: Data?, text: String, revision: String) -> Bool {
        if let lastRemoteRevision, lastRemoteRevision == revision, frame != nil {
            return false
        }
        lastRemoteRevision = revision
        lastSnapshot = CachedSnapshot(columns: columns, rows: rows, vt: vt, text: text)
        guard let engine else { return false }
        let resolvedCols = columns > 0 ? columns : (frame?.columns ?? 100)
        let resolvedRows = rows > 0 ? rows : (frame?.rows ?? 32)
        frame = engine.loadSnapshot(columns: resolvedCols, rows: resolvedRows, vt: vt, fallbackText: text)
        frameRevision &+= 1
        return true
    }

    private static func shouldFallbackToLegacy(_ error: BridgeError) -> Bool {
        ["not_found", "provider_api_unavailable", "terminal_not_found"].contains(error.code)
    }

    private static func fallbackEncode(key: GhosttyVirtualKey, modifiers: GhosttyKeyModifiers) -> String? {
        switch key {
        case .enter: return "\r"
        case .tab: return modifiers.contains(.shift) ? "\u{1b}[Z" : "\t"
        case .escape: return "\u{1b}"
        case .backspace: return "\u{7f}"
        case .delete: return "\u{1b}[3~"
        case .arrowUp: return "\u{1b}[A"
        case .arrowDown: return "\u{1b}[B"
        case .arrowRight: return "\u{1b}[C"
        case .arrowLeft: return "\u{1b}[D"
        case .home: return "\u{1b}[H"
        case .end: return "\u{1b}[F"
        case .pageUp: return "\u{1b}[5~"
        case .pageDown: return "\u{1b}[6~"
        case .insert: return "\u{1b}[2~"
        default:
            if let ch = modifiers.contains(.shift) ? (key.shiftedCharacter ?? key.unshiftedCharacter) : key.unshiftedCharacter {
                if modifiers.contains(.control), let ascii = ch.lowercased().utf8.first, ascii >= 97 && ascii <= 122 {
                    return String(UnicodeScalar(ascii - 96))
                }
                if modifiers.contains(.alt) { return "\u{1b}" + String(ch) }
                return String(ch)
            }
            return nil
        }
    }
}
