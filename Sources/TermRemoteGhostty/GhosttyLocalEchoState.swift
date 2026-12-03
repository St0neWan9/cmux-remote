import Foundation

/// Mosh-style local echo prediction state for low-latency mobile typing over high-RTT links.
///
/// Printable characters and Backspaces typed by the user appear immediately at the terminal cursor
/// (0 ms local latency), then smoothly reconcile as remote frames confirm the echoed prefix or
/// finish draining all in-flight inputs.
public struct GhosttyLocalEchoState: Sendable, Equatable {
    public private(set) var predictedText: String = ""
    public private(set) var pendingBackspaces: Int = 0
    public private(set) var revision: Int = 0

    private var baseRowBeforeCursor: String = ""
    private var lastEditUptimeNs: UInt64 = 0
    private var lastSendFinishedUptimeNs: UInt64 = 0
    private var lastSendSequence: Int = 0
    private var activeGeneration: Int = 0

    public var isEmpty: Bool {
        predictedText.isEmpty && pendingBackspaces == 0
    }

    public init() {}

    /// Records locally typed printable text immediately before network transmission.
    public mutating func predictInsert(_ text: String, currentFrame: GhosttyTerminalFrame?, nowNs: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        guard !text.isEmpty else { return }
        if text.contains("\r") || text.contains("\n") || text.contains("\u{1b}") || text.contains("\u{7f}") {
            clear()
            return
        }
        if isEmpty {
            baseRowBeforeCursor = Self.textBeforeCursor(in: currentFrame)
        }
        let remaining = max(0, 200 - predictedText.count)
        guard remaining > 0 else { return }
        predictedText += String(text.prefix(remaining))
        lastEditUptimeNs = nowNs
        activeGeneration &+= 1
        revision &+= 1
    }

    /// Records a local Backspace immediately before network transmission.
    public mutating func predictBackspace(currentFrame: GhosttyTerminalFrame?, nowNs: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        if !predictedText.isEmpty {
            predictedText.removeLast()
            lastEditUptimeNs = nowNs
            activeGeneration &+= 1
            revision &+= 1
            return
        }
        if isEmpty {
            baseRowBeforeCursor = Self.textBeforeCursor(in: currentFrame)
        }
        if pendingBackspaces < 32 {
            pendingBackspaces += 1
            lastEditUptimeNs = nowNs
            activeGeneration &+= 1
            revision &+= 1
        }
    }

    /// Clears all local predictions (e.g. Enter, Esc, Tab, Arrows, Ctrl/Alt combos, or disconnect).
    public mutating func clear() {
        guard !isEmpty else { return }
        predictedText = ""
        pendingBackspaces = 0
        baseRowBeforeCursor = ""
        revision &+= 1
    }

    /// Marks the moment the latest input batch finished writing to the remote Bridge.
    public mutating func markInputDispatched(nowNs: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        lastSendSequence = activeGeneration
        lastSendFinishedUptimeNs = nowNs
    }

    /// Reconciles local predictions against a freshly received remote `GhosttyTerminalFrame`.
    /// - Parameters:
    ///   - frame: The latest remote frame (may be unchanged from previous poll).
    ///   - frameChanged: Whether the remote frame content actually changed on this poll.
    ///   - hasPendingInput: Whether any input requests are still queued or in flight.
    ///   - fetchedAfterLastSend: Whether this screen fetch started AFTER the last input completed.
    public mutating func reconcile(
        with frame: GhosttyTerminalFrame?,
        frameChanged: Bool,
        hasPendingInput: Bool,
        fetchedAfterLastSend: Bool,
        nowNs: UInt64 = DispatchTime.now().uptimeNanoseconds
    ) {
        guard !isEmpty else { return }

        // Hard safety TTL (2.5s) when idle so non-echoing prompts (passwords / TUI menus) never stick.
        let idleNs = nowNs >= lastEditUptimeNs ? (nowNs - lastEditUptimeNs) : 0
        if !hasPendingInput && idleNs > 2_500_000_000 {
            clear()
            return
        }

        let currentBeforeCursor = Self.textBeforeCursor(in: frame)

        // Trim any leading prefix of `predictedText` that has already appeared on the remote cursor line.
        if !predictedText.isEmpty && currentBeforeCursor != baseRowBeforeCursor {
            let confirmed = Self.confirmedPrefixCount(
                predicted: predictedText,
                previousRemote: baseRowBeforeCursor,
                currentRemote: currentBeforeCursor
            )
            if confirmed > 0 {
                predictedText.removeFirst(confirmed)
                baseRowBeforeCursor = currentBeforeCursor
                revision &+= 1
                if isEmpty { return }
            }
        }

        // When all queued inputs have completed and we fetched a remote frame AFTER the latest edit was sent:
        if !hasPendingInput && fetchedAfterLastSend && lastSendSequence == activeGeneration {
            let sinceSendNs = nowNs >= lastSendFinishedUptimeNs ? (nowNs - lastSendFinishedUptimeNs) : 0
            // Clear immediately if the remote frame updated (authoritative screen arrived), or after 350ms grace
            // for TUIs that swallow the key without echoing (e.g. menu choices / passwords).
            if frameChanged || currentBeforeCursor != baseRowBeforeCursor || sinceSendNs >= 350_000_000 {
                clear()
            }
        }
    }

    /// Computes how many leading characters of `predicted` are confirmed by the remote line delta.
    static func confirmedPrefixCount(predicted: String, previousRemote: String, currentRemote: String) -> Int {
        guard !predicted.isEmpty else { return 0 }
        // Fast path: remote line simply grew by appending a prefix of `predicted`.
        if currentRemote.hasPrefix(previousRemote) {
            let delta = String(currentRemote.dropFirst(previousRemote.count))
            if !delta.isEmpty && predicted.hasPrefix(delta) {
                return delta.count
            }
        }
        // Fallback: check longest prefix of `predicted` matching the suffix of `currentRemote`
        // (handles line wraps or placeholder text disappearing when typing begins).
        let predChars = Array(predicted)
        let maxCheck = min(predChars.count, currentRemote.count)
        if maxCheck > 0 {
            for len in stride(from: maxCheck, through: 1, by: -1) {
                let candidate = String(predChars[0..<len])
                if currentRemote.hasSuffix(candidate) {
                    return len
                }
            }
        }
        return 0
    }

    /// Extracts visible text on the active cursor row up to the cursor column (supports Ink inverse cursors).
    static func textBeforeCursor(in frame: GhosttyTerminalFrame?) -> String {
        guard let frame, !frame.grid.isEmpty else { return "" }
        guard let anchor = resolveCursorAnchor(in: frame), anchor.row < frame.grid.count else { return "" }
        let row = frame.grid[anchor.row]
        let limit = min(max(0, anchor.col), row.count)
        guard limit > 0 else { return "" }
        var out = ""
        out.reserveCapacity(limit)
        for col in 0..<limit {
            let cell = row[col]
            guard cell.width > 0 else { continue }
            out += cell.text.isEmpty ? " " : cell.text
        }
        return out
    }

    /// Locates the active text cursor cell (hardware cursor if visible, else Ink inverse-video cursor cell).
    public static func resolveCursorAnchor(in frame: GhosttyTerminalFrame) -> (col: Int, row: Int)? {
        guard !frame.grid.isEmpty else { return nil }
        if frame.cursorVisible, let cx = frame.cursorX, let cy = frame.cursorY,
           cy >= 0, cy < frame.grid.count {
            return (max(0, cx), cy)
        }
        let lowerBound = max(0, frame.grid.count - 12)
        for rowIdx in stride(from: frame.grid.count - 1, through: lowerBound, by: -1) {
            let row = frame.grid[rowIdx]
            if let colIdx = row.firstIndex(where: { $0.isInverse && $0.width > 0 }) {
                return (colIdx, rowIdx)
            }
        }
        return nil
    }
}
