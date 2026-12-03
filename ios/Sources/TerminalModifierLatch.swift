import Foundation
import TermRemoteGhostty

/// Three-state sticky modifier state (off -> one-shot -> locked -> off) shared between the PC keyboard and IME quick bar.
struct TerminalModifierLatch: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case off
        case oneShot
        case locked

        var isActive: Bool { self != .off }
        var isLocked: Bool { self == .locked }

        mutating func advance() {
            switch self {
            case .off: self = .oneShot
            case .oneShot: self = .locked
            case .locked: self = .off
            }
        }
    }

    var control: State = .off
    var alt: State = .off
    var shift: State = .off
    var superKey: State = .off

    var ghosttyModifiers: GhosttyKeyModifiers {
        var result: GhosttyKeyModifiers = []
        if control.isActive { result.insert(.control) }
        if alt.isActive { result.insert(.alt) }
        if shift.isActive { result.insert(.shift) }
        if superKey.isActive { result.insert(.superKey) }
        return result
    }

    var hasAnyActive: Bool {
        control.isActive || alt.isActive || shift.isActive || superKey.isActive
    }

    /// Releases any one-shot modifiers after a non-modifier key has been dispatched, preserving locked modifiers.
    mutating func consumeOneShots() {
        if control == .oneShot { control = .off }
        if alt == .oneShot { alt = .off }
        if shift == .oneShot { shift = .off }
        if superKey == .oneShot { superKey = .off }
    }

    mutating func clearAll() {
        control = .off
        alt = .off
        shift = .off
        superKey = .off
    }
}
