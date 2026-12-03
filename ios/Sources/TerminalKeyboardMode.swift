import Foundation

/// Active virtual input surface for the conversation terminal mirror.
enum TerminalKeyboardMode: String, Equatable, Sendable {
    case none
    /// Native iOS system IME (Chinese Pinyin, English, voice dictation, emoji) with a quick terminal accessory bar.
    case ime
    /// Full virtual PC keyboard with Escape, Tab, F1-F12, navigation keys, modifiers (Ctrl/Alt/Shift/Super), and arrows.
    case pcFull
}
