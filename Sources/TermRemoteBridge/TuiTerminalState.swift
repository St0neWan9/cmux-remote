import Foundation
import SwiftTerm
import TermRemoteCore

/// Bounded daemon VT state decoded only on the Bridge, including faint prompt placeholders.
struct TuiTerminalState: Sendable {
    let rows: [String]
    let typedRows: [String]
    /// Rows with both SGR faint (`.dim`) and neutral muted-gray placeholder text masked out.
    /// Antigravity draws empty-composer mode placeholders in 24-bit muted gray rather than SGR dim,
    /// while user-typed drafts use the terminal's default foreground.
    let unmutedRows: [String]
    let pasteEnabled: Bool
    init(_ payload: JSONValue) throws {
        guard let columns = payload["cols"].int, (1...500).contains(columns), let count = payload["rows"].int, (1...200).contains(count),
              let encoded = payload["state_base64"].string, encoded.utf8.count <= 1_398_104,
              let data = Data(base64Encoded: encoded), data.count <= 1_048_576 else { throw BridgeError("invalid_response", "The daemon terminal state is invalid.", status: 502) }
        try self.init(columns: columns, rows: count, vt: data)
    }
    /// Decodes escape sequences that redraw a screen of this size, as cmux-tui's replay and Rex's `vt` format do.
    init(columns: Int, rows count: Int, vt data: Data, pasteEnabledOverride: Bool? = nil) throws {
        guard (1...500).contains(columns), (1...200).contains(count), data.count <= 1_048_576 else {
            throw BridgeError("invalid_response", "The terminal state is invalid.", status: 502)
        }
        // Canonical grid replays need no graphics payloads; keep decode-only parsing bounded.
        let raw = String(decoding: data, as: UTF8.self)
        guard !raw.contains("\u{1b}P"), !raw.contains("\u{1b}_"), !raw.contains("\u{90}"), !raw.contains("\u{9f}") else { throw BridgeError("unsupported", "This terminal replay contains unsupported graphics/control payloads.", status: 422) }
        let sink = TuiTerminalSink(), terminal = Terminal(delegate: sink, options: TerminalOptions(cols: columns, rows: count, scrollback: 0, enableSixelReported: false, kittyImageCacheLimitBytes: 0))
        terminal.feed(byteArray: Array(data))
        var plain: [String] = [], visible: [String] = [], unmuted: [String] = []
        for row in 0..<count {
            var text = "", nonFaint = "", nonMuted = ""
            for col in 0..<columns {
                guard let cell = terminal.getCharData(col: col, row: row), cell.width != 0 else { continue }
                let character = terminal.getCharacter(for: cell), value = character == "\0" ? " " : String(character)
                let blank = String(repeating: " ", count: max(1, Int(cell.width)))
                let isDim = cell.attribute.style.contains(.dim)
                text += value
                nonFaint += isDim ? blank : value
                nonMuted += (isDim || Self.isMutedPlaceholderStyle(cell.attribute)) ? blank : value
            }
            plain.append(text); visible.append(nonFaint); unmuted.append(nonMuted)
        }
        rows = plain; typedRows = visible; unmutedRows = unmuted
        pasteEnabled = pasteEnabledOverride ?? terminal.bracketedPasteMode
    }

    private static func isMutedPlaceholderStyle(_ attribute: Attribute) -> Bool {
        guard (attribute.bg == .defaultColor || attribute.bg == .defaultInvertedColor),
              !attribute.style.contains(.bold),
              !attribute.style.contains(.inverse) else { return false }
        switch attribute.fg {
        case .trueColor(let r, let g, let b):
            let low = min(r, min(g, b)), high = max(r, max(g, b))
            return low >= 80 && high <= 185 && (high - low) <= 24
        case .ansi256(let code):
            return code == 8 || (240...248).contains(code)
        case .defaultColor, .defaultInvertedColor:
            return false
        }
    }
}
