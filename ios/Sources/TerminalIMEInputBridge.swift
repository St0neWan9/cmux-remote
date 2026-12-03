import SwiftUI
import UIKit

/// Bridges the native iOS system keyboard / IME into the remote terminal without breaking marked-text composition.
struct TerminalIMEInputBridge: UIViewRepresentable {
    let active: Bool
    let isDark: Bool
    let placeholder: String
    let onCommitText: (String) -> Void
    let onBackspace: () -> Void
    let onEnter: () -> Void
    let onComposingChanged: (Bool) -> Void
    let onDidResign: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> TerminalIMETextView {
        let view = TerminalIMETextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.font = UIFont.monospacedSystemFont(ofSize: 15, weight: .regular)
        view.textColor = isDark
            ? UIColor(red: 0xF1 / 255.0, green: 0xF2 / 255.0, blue: 0xED / 255.0, alpha: 1.0)
            : UIColor(red: 0x22 / 255.0, green: 0x25 / 255.0, blue: 0x20 / 255.0, alpha: 1.0)
        view.tintColor = isDark
            ? UIColor(red: 0x8B / 255.0, green: 0xB4 / 255.0, blue: 0xFF / 255.0, alpha: 1.0)
            : UIColor(red: 0x25 / 255.0, green: 0x63 / 255.0, blue: 0xEB / 255.0, alpha: 1.0)
        view.autocapitalizationType = .none
        view.autocorrectionType = .default
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.returnKeyType = .send
        view.keyboardAppearance = isDark ? .dark : .light
        view.isScrollEnabled = false
        view.textContainerInset = UIEdgeInsets(top: 6, left: 4, bottom: 6, right: 4)
        view.text = TerminalIMETextView.sentinel
        view.selectedRange = NSRange(location: 1, length: 0)
        view.accessibilityLabel = placeholder
        view.onDeleteWhenEmpty = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onBackspace()
        }
        return view
    }

    func updateUIView(_ uiView: TerminalIMETextView, context: Context) {
        context.coordinator.parent = self
        uiView.textColor = isDark
            ? UIColor(red: 0xF1 / 255.0, green: 0xF2 / 255.0, blue: 0xED / 255.0, alpha: 1.0)
            : UIColor(red: 0x22 / 255.0, green: 0x25 / 255.0, blue: 0x20 / 255.0, alpha: 1.0)
        uiView.tintColor = isDark
            ? UIColor(red: 0x8B / 255.0, green: 0xB4 / 255.0, blue: 0xFF / 255.0, alpha: 1.0)
            : UIColor(red: 0x25 / 255.0, green: 0x63 / 255.0, blue: 0xEB / 255.0, alpha: 1.0)
        let desiredAppearance: UIKeyboardAppearance = isDark ? .dark : .light
        if uiView.keyboardAppearance != desiredAppearance {
            uiView.keyboardAppearance = desiredAppearance
            if uiView.isFirstResponder { uiView.reloadInputViews() }
        }
        let shouldFocus = active
        if shouldFocus && !uiView.isFirstResponder {
            Task { @MainActor [weak uiView] in
                guard let uiView, shouldFocus, !uiView.isFirstResponder else { return }
                uiView.becomeFirstResponder()
            }
        } else if !shouldFocus && uiView.isFirstResponder {
            Task { @MainActor [weak uiView] in
                guard let uiView, !shouldFocus, uiView.isFirstResponder else { return }
                uiView.resignFirstResponder()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: TerminalIMEInputBridge
        private var resetting = false

        init(parent: TerminalIMEInputBridge) {
            self.parent = parent
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            if text == "\n", textView.markedTextRange == nil {
                flushCommitted(from: textView)
                parent.onEnter()
                return false
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !resetting else { return }
            let composing = textView.markedTextRange != nil
            parent.onComposingChanged(composing)
            guard !composing else { return }
            flushCommitted(from: textView)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            parent.onComposingChanged(false)
            if parent.active {
                parent.onDidResign()
            }
        }

        private func flushCommitted(from textView: UITextView) {
            let raw = textView.text ?? ""
            let committed = raw.replacingOccurrences(of: TerminalIMETextView.sentinel, with: "")
            resetting = true
            textView.text = TerminalIMETextView.sentinel
            textView.selectedRange = NSRange(location: 1, length: 0)
            resetting = false
            parent.onComposingChanged(false)
            if !committed.isEmpty {
                parent.onCommitText(committed)
            }
        }
    }
}
