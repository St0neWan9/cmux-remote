import Foundation
import GhosttyVt

/// Physical PC/Mac keys mapped directly to `GhosttyKey` for terminal key encoding.
public enum GhosttyVirtualKey: Sendable, Hashable, CaseIterable {
    case escape
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
    case backquote
    case digit1, digit2, digit3, digit4, digit5, digit6, digit7, digit8, digit9, digit0
    case minus, equal, backspace
    case tab
    case q, w, e, r, t, y, u, i, o, p, bracketLeft, bracketRight, backslash
    case a, s, d, f, g, h, j, k, l, semicolon, quote, enter
    case z, x, c, v, b, n, m, comma, period, slash
    case space
    case arrowUp, arrowDown, arrowLeft, arrowRight
    case home, end, pageUp, pageDown, insert, delete

    var cKey: GhosttyKey {
        switch self {
        case .escape: return GHOSTTY_KEY_ESCAPE
        case .f1: return GHOSTTY_KEY_F1
        case .f2: return GHOSTTY_KEY_F2
        case .f3: return GHOSTTY_KEY_F3
        case .f4: return GHOSTTY_KEY_F4
        case .f5: return GHOSTTY_KEY_F5
        case .f6: return GHOSTTY_KEY_F6
        case .f7: return GHOSTTY_KEY_F7
        case .f8: return GHOSTTY_KEY_F8
        case .f9: return GHOSTTY_KEY_F9
        case .f10: return GHOSTTY_KEY_F10
        case .f11: return GHOSTTY_KEY_F11
        case .f12: return GHOSTTY_KEY_F12
        case .backquote: return GHOSTTY_KEY_BACKQUOTE
        case .digit1: return GHOSTTY_KEY_DIGIT_1
        case .digit2: return GHOSTTY_KEY_DIGIT_2
        case .digit3: return GHOSTTY_KEY_DIGIT_3
        case .digit4: return GHOSTTY_KEY_DIGIT_4
        case .digit5: return GHOSTTY_KEY_DIGIT_5
        case .digit6: return GHOSTTY_KEY_DIGIT_6
        case .digit7: return GHOSTTY_KEY_DIGIT_7
        case .digit8: return GHOSTTY_KEY_DIGIT_8
        case .digit9: return GHOSTTY_KEY_DIGIT_9
        case .digit0: return GHOSTTY_KEY_DIGIT_0
        case .minus: return GHOSTTY_KEY_MINUS
        case .equal: return GHOSTTY_KEY_EQUAL
        case .backspace: return GHOSTTY_KEY_BACKSPACE
        case .tab: return GHOSTTY_KEY_TAB
        case .q: return GHOSTTY_KEY_Q
        case .w: return GHOSTTY_KEY_W
        case .e: return GHOSTTY_KEY_E
        case .r: return GHOSTTY_KEY_R
        case .t: return GHOSTTY_KEY_T
        case .y: return GHOSTTY_KEY_Y
        case .u: return GHOSTTY_KEY_U
        case .i: return GHOSTTY_KEY_I
        case .o: return GHOSTTY_KEY_O
        case .p: return GHOSTTY_KEY_P
        case .bracketLeft: return GHOSTTY_KEY_BRACKET_LEFT
        case .bracketRight: return GHOSTTY_KEY_BRACKET_RIGHT
        case .backslash: return GHOSTTY_KEY_BACKSLASH
        case .a: return GHOSTTY_KEY_A
        case .s: return GHOSTTY_KEY_S
        case .d: return GHOSTTY_KEY_D
        case .f: return GHOSTTY_KEY_F
        case .g: return GHOSTTY_KEY_G
        case .h: return GHOSTTY_KEY_H
        case .j: return GHOSTTY_KEY_J
        case .k: return GHOSTTY_KEY_K
        case .l: return GHOSTTY_KEY_L
        case .semicolon: return GHOSTTY_KEY_SEMICOLON
        case .quote: return GHOSTTY_KEY_QUOTE
        case .enter: return GHOSTTY_KEY_ENTER
        case .z: return GHOSTTY_KEY_Z
        case .x: return GHOSTTY_KEY_X
        case .c: return GHOSTTY_KEY_C
        case .v: return GHOSTTY_KEY_V
        case .b: return GHOSTTY_KEY_B
        case .n: return GHOSTTY_KEY_N
        case .m: return GHOSTTY_KEY_M
        case .comma: return GHOSTTY_KEY_COMMA
        case .period: return GHOSTTY_KEY_PERIOD
        case .slash: return GHOSTTY_KEY_SLASH
        case .space: return GHOSTTY_KEY_SPACE
        case .arrowUp: return GHOSTTY_KEY_ARROW_UP
        case .arrowDown: return GHOSTTY_KEY_ARROW_DOWN
        case .arrowLeft: return GHOSTTY_KEY_ARROW_LEFT
        case .arrowRight: return GHOSTTY_KEY_ARROW_RIGHT
        case .home: return GHOSTTY_KEY_HOME
        case .end: return GHOSTTY_KEY_END
        case .pageUp: return GHOSTTY_KEY_PAGE_UP
        case .pageDown: return GHOSTTY_KEY_PAGE_DOWN
        case .insert: return GHOSTTY_KEY_INSERT
        case .delete: return GHOSTTY_KEY_DELETE
        }
    }

    /// Unshifted ASCII character for printable keys, or `nil` for non-printable control/navigation keys.
    public var unshiftedCharacter: Character? {
        switch self {
        case .backquote: return "`"
        case .digit1: return "1"
        case .digit2: return "2"
        case .digit3: return "3"
        case .digit4: return "4"
        case .digit5: return "5"
        case .digit6: return "6"
        case .digit7: return "7"
        case .digit8: return "8"
        case .digit9: return "9"
        case .digit0: return "0"
        case .minus: return "-"
        case .equal: return "="
        case .q: return "q"
        case .w: return "w"
        case .e: return "e"
        case .r: return "r"
        case .t: return "t"
        case .y: return "y"
        case .u: return "u"
        case .i: return "i"
        case .o: return "o"
        case .p: return "p"
        case .bracketLeft: return "["
        case .bracketRight: return "]"
        case .backslash: return "\\"
        case .a: return "a"
        case .s: return "s"
        case .d: return "d"
        case .f: return "f"
        case .g: return "g"
        case .h: return "h"
        case .j: return "j"
        case .k: return "k"
        case .l: return "l"
        case .semicolon: return ";"
        case .quote: return "'"
        case .z: return "z"
        case .x: return "x"
        case .c: return "c"
        case .v: return "v"
        case .b: return "b"
        case .n: return "n"
        case .m: return "m"
        case .comma: return ","
        case .period: return "."
        case .slash: return "/"
        case .space: return " "
        default: return nil
        }
    }

    /// Shifted ASCII character for printable keys, or `nil` for non-printable keys.
    public var shiftedCharacter: Character? {
        switch self {
        case .backquote: return "~"
        case .digit1: return "!"
        case .digit2: return "@"
        case .digit3: return "#"
        case .digit4: return "$"
        case .digit5: return "%"
        case .digit6: return "^"
        case .digit7: return "&"
        case .digit8: return "*"
        case .digit9: return "("
        case .digit0: return ")"
        case .minus: return "_"
        case .equal: return "+"
        case .bracketLeft: return "{"
        case .bracketRight: return "}"
        case .backslash: return "|"
        case .semicolon: return ":"
        case .quote: return "\""
        case .comma: return "<"
        case .period: return ">"
        case .slash: return "?"
        case .space: return " "
        default:
            guard let base = unshiftedCharacter, base.isLetter else { return nil }
            return Character(base.uppercased())
        }
    }

    /// Resolves a single ASCII character back to its virtual key and whether Shift was needed.
    public static func fromASCII(_ character: Character) -> (key: GhosttyVirtualKey, shifted: Bool)? {
        for key in allCases {
            if key.unshiftedCharacter == character { return (key, false) }
            if key.shiftedCharacter == character && key.shiftedCharacter != key.unshiftedCharacter {
                return (key, true)
            }
        }
        return nil
    }
}
