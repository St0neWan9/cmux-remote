import UIKit
import TermRemoteGhostty

/// Hidden `UITextView` responder that attaches the native iOS IME (Chinese Pinyin, voice,
/// emoji, English, hardware keyboard) directly to the terminal viewport without showing a
/// separate native text input box.
final class TerminalIMETextView: UITextView {
    static let sentinel = "\u{200B}"
    var onDeleteWhenEmpty: (() -> Void)?
    var onHardwareKey: ((GhosttyVirtualKey, GhosttyKeyModifiers) -> Void)?
    var onPasteText: ((String) -> Void)?

    override func caretRect(for position: UITextPosition) -> CGRect {
        .zero
    }

    override func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        []
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(UIResponderStandardEditActions.paste(_:))
    }

    override func paste(_ sender: Any?) {
        if let text = UIPasteboard.general.string, !text.isEmpty {
            onPasteText?(text)
        }
    }

    override func deleteBackward() {
        let stripped = (text ?? "").replacingOccurrences(of: Self.sentinel, with: "")
        if markedTextRange == nil && stripped.isEmpty {
            onDeleteWhenEmpty?()
            if text != Self.sentinel {
                text = Self.sentinel
                selectedRange = NSRange(location: 1, length: 0)
            }
            return
        }
        super.deleteBackward()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            guard let uiKey = press.key else { continue }
            if markedTextRange != nil { continue }
            if let mapped = Self.mapHardwareKey(uiKey) {
                onHardwareKey?(mapped.key, mapped.modifiers)
                handled = true
            }
        }
        if !handled {
            super.pressesBegan(presses, with: event)
        }
    }

    private static func mapHardwareKey(_ uiKey: UIKey) -> (key: GhosttyVirtualKey, modifiers: GhosttyKeyModifiers)? {
        var mods: GhosttyKeyModifiers = []
        if uiKey.modifierFlags.contains(.shift) { mods.insert(.shift) }
        if uiKey.modifierFlags.contains(.control) { mods.insert(.control) }
        if uiKey.modifierFlags.contains(.alternate) { mods.insert(.alt) }
        if uiKey.modifierFlags.contains(.command) { mods.insert(.superKey) }

        switch uiKey.keyCode {
        case .keyboardEscape: return (.escape, mods)
        case .keyboardTab: return (.tab, mods)
        case .keyboardUpArrow: return (.arrowUp, mods)
        case .keyboardDownArrow: return (.arrowDown, mods)
        case .keyboardLeftArrow: return (.arrowLeft, mods)
        case .keyboardRightArrow: return (.arrowRight, mods)
        case .keyboardDeleteForward: return (.delete, mods)
        case .keyboardHome: return (.home, mods)
        case .keyboardEnd: return (.end, mods)
        case .keyboardPageUp: return (.pageUp, mods)
        case .keyboardPageDown: return (.pageDown, mods)
        default:
            if mods.contains(.control) || mods.contains(.alt),
               let first = uiKey.charactersIgnoringModifiers.first,
               let mapped = GhosttyVirtualKey.fromASCII(first) {
                if mapped.shifted { mods.insert(.shift) }
                return (mapped.key, mods)
            }
            return nil
        }
    }
}
