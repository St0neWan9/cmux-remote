import SwiftUI
import UIKit
import TermRemoteGhostty

/// Invisible native iOS IME bridge attached directly to the terminal viewport so typing,
/// Chinese Pinyin composition, voice dictation, Backspace, Return, and hardware keys operate
/// the remote terminal's own input box directly without a separate native text field.
struct TerminalIMEInputBridge: UIViewRepresentable {
    let active: Bool
    let focusTrigger: Int
    let isDark: Bool
    let accessibilityLabelText: String
    let onCommitText: (String) -> Void
    let onBackspace: () -> Void
    let onEnter: () -> Void
    let onHardwareKey: (GhosttyVirtualKey, GhosttyKeyModifiers) -> Void
    let onPasteText: (String) -> Void
    let onComposingTextChanged: (String) -> Void
    let onDidResign: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> TerminalIMETextView {
        let view = TerminalIMETextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.textColor = .clear
        view.tintColor = .clear
        view.font = UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.returnKeyType = .default
        view.keyboardAppearance = isDark ? .dark : .light
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.text = TerminalIMETextView.sentinel
        view.selectedRange = NSRange(location: 1, length: 0)
        view.accessibilityLabel = accessibilityLabelText
        view.onDeleteWhenEmpty = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onBackspace()
        }
        view.onHardwareKey = { [weak coordinator = context.coordinator] key, mods in
            coordinator?.parent.onHardwareKey(key, mods)
        }
        view.onPasteText = { [weak coordinator = context.coordinator] text in
            coordinator?.parent.onPasteText(text)
        }
        return view
    }

    func updateUIView(_ uiView: TerminalIMETextView, context: Context) {
        context.coordinator.parent = self
        let desiredAppearance: UIKeyboardAppearance = isDark ? .dark : .light
        if uiView.keyboardAppearance != desiredAppearance {
            uiView.keyboardAppearance = desiredAppearance
            if uiView.isFirstResponder { uiView.reloadInputViews() }
        }
        let triggerChanged = context.coordinator.lastFocusTrigger != focusTrigger
        context.coordinator.lastFocusTrigger = focusTrigger

        let shouldFocus = active
        if shouldFocus && (!uiView.isFirstResponder || triggerChanged) {
            Task { @MainActor [weak uiView] in
                guard let uiView, shouldFocus else { return }
                if !uiView.isFirstResponder {
                    uiView.becomeFirstResponder()
                }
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
        var lastFocusTrigger = 0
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
            if let markedRange = textView.markedTextRange {
                let marked = (textView.text(in: markedRange) ?? "")
                    .replacingOccurrences(of: TerminalIMETextView.sentinel, with: "")
                parent.onComposingTextChanged(marked)
                return
            }
            flushCommitted(from: textView)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            parent.onComposingTextChanged("")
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
            parent.onComposingTextChanged("")
            if !committed.isEmpty {
                parent.onCommitText(committed)
            }
        }
    }
}
