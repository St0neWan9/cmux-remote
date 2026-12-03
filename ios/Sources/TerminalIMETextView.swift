import UIKit

/// Custom `UITextView` that preserves native iOS IME composition (Chinese Pinyin, voice, emoji)
/// while still forwarding Backspace presses when the buffer is empty.
final class TerminalIMETextView: UITextView {
    static let sentinel = "\u{200B}"
    var onDeleteWhenEmpty: (() -> Void)?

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
}
