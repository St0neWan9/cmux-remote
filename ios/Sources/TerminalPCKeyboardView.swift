import SwiftUI
import UIKit
import TermRemoteGhostty

/// UU-Remote-style full virtual PC keyboard with Escape, Tab, F1-F12, navigation keys,
/// sticky/locked modifiers (Ctrl/Alt/Shift/Super), full QWERTY+symbols, and inverted-T arrows.
struct TerminalPCKeyboardView: View {
    @Binding var modifiers: TerminalModifierLatch
    let palette: TerminalChromePalette
    let enabled: Bool
    let onKey: (GhosttyVirtualKey) -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showFunctionKeys = false
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    private var shifted: Bool { modifiers.shift.isActive }
    private var isCompactHeight: Bool { verticalSizeClass == .compact }
    private var fnKeyHeight: CGFloat { isCompactHeight ? 26 : 34 }
    private var mainKeyHeight: CGFloat { isCompactHeight ? 28 : 38 }
    private var bottomKeyHeight: CGFloat { isCompactHeight ? 30 : 40 }
    private var rowSpacing: CGFloat { isCompactHeight ? 3 : 5 }

    private var panelBackground: Color { palette.keyboardPanel }
    private var keyFill: Color { palette.keyFill }
    private var specialKeyFill: Color { palette.specialKeyFill }
    private var keyBorder: Color { palette.keyBorder }
    private var keyInk: Color { palette.primaryInk }
    private var secondaryInk: Color { palette.secondaryInk }
    private var brandBlue: Color { palette.brandBlue }
    private var softBlue: Color { palette.softBlue }
    private var lightBlueInk: Color { palette.accentInk }

    var body: some View {
        VStack(spacing: rowSpacing) {
            functionAndNavRow
            numberRow
            qwertyRow
            asdfRow
            zxcvRow
            bottomRow
        }
        .padding(.horizontal, 5)
        .padding(.vertical, isCompactHeight ? 3 : 6)
        .background(panelBackground)
        .opacity(enabled ? 1.0 : 0.45)
        .allowsHitTesting(enabled)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mirror.pc_keyboard")
    }

    // MARK: - Row 0: Esc / Tab / Nav or F1-F12 / Fn

    private var functionAndNavRow: some View {
        HStack(spacing: 4) {
            keyButton(label: "Esc", key: .escape, special: true, minWidth: 38, height: fnKeyHeight)
            keyButton(label: "Tab", key: .tab, special: true, minWidth: 38, height: fnKeyHeight)

            if showFunctionKeys {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Self.functionKeys, id: \.0) { label, key in
                            keyButton(label: label, key: key, special: true, minWidth: 36, height: fnKeyHeight)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 4) {
                    keyButton(label: "Home", key: .home, special: true, height: fnKeyHeight)
                    keyButton(label: "End", key: .end, special: true, height: fnKeyHeight)
                    keyButton(label: "PgUp", key: .pageUp, special: true, height: fnKeyHeight)
                    keyButton(label: "PgDn", key: .pageDown, special: true, height: fnKeyHeight)
                    keyButton(label: "Ins", key: .insert, special: true, height: fnKeyHeight)
                    keyButton(label: "Del", key: .delete, special: true, height: fnKeyHeight)
                }
                .frame(maxWidth: .infinity)
            }

            Button {
                haptic.impactOccurred()
                showFunctionKeys.toggle()
            } label: {
                Text(verbatim: "Fn")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(showFunctionKeys ? Color.white : lightBlueInk)
                    .frame(width: 34, height: fnKeyHeight)
                    .background(showFunctionKeys ? brandBlue : softBlue, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(lightBlueInk.opacity(0.35), lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "mirror.key.fn"))
            .accessibilityIdentifier("mirror.key.fn")
        }
    }

    // MARK: - Row 1: ` 1 2 3 4 5 6 7 8 9 0 - = Backspace

    private var numberRow: some View {
        HStack(spacing: 3) {
            ForEach(Self.numberKeys, id: \.self) { key in
                printableKeyButton(key, height: mainKeyHeight)
            }
            repeatableKeyButton(symbol: "delete.left", accessibility: String(localized: "mirror.key.backspace"), key: .backspace, special: true, widthWeight: 1.45, height: mainKeyHeight)
        }
    }

    // MARK: - Row 2: Q W E R T Y U I O P [ ] \

    private var qwertyRow: some View {
        HStack(spacing: 3) {
            ForEach(Self.qwertyKeys, id: \.self) { key in
                printableKeyButton(key, height: mainKeyHeight)
            }
        }
    }

    // MARK: - Row 3: A S D F G H J K L ; ' Enter

    private var asdfRow: some View {
        HStack(spacing: 3) {
            ForEach(Self.asdfKeys, id: \.self) { key in
                printableKeyButton(key, height: mainKeyHeight)
            }
            keyButton(symbol: "return", accessibility: String(localized: "mirror.key.enter"), key: .enter, accent: true, minWidth: 44, height: mainKeyHeight)
        }
    }

    // MARK: - Row 4: Shift Z X C V B N M , . / Up

    private var zxcvRow: some View {
        HStack(spacing: 3) {
            modifierButton(
                label: "⇧",
                accessibility: String(localized: "mirror.key.shift"),
                identifier: "mirror.key.shift",
                state: modifiers.shift,
                minWidth: 38,
                height: mainKeyHeight
            ) { modifiers.shift.advance() }

            ForEach(Self.zxcvKeys, id: \.self) { key in
                printableKeyButton(key, height: mainKeyHeight)
            }

            repeatableKeyButton(symbol: "arrow.up", accessibility: String(localized: "mirror.key.up"), key: .arrowUp, special: true, widthWeight: 1.15, height: mainKeyHeight)
        }
    }

    // MARK: - Row 5: Ctrl Alt Super Space Left Down Right

    private var bottomRow: some View {
        HStack(spacing: 4) {
            modifierButton(
                label: "Ctrl",
                accessibility: String(localized: "mirror.key.ctrl"),
                identifier: "mirror.key.ctrl",
                state: modifiers.control,
                minWidth: 44,
                height: bottomKeyHeight
            ) { modifiers.control.advance() }

            modifierButton(
                label: "Alt",
                accessibility: String(localized: "mirror.key.alt"),
                identifier: "mirror.key.alt",
                state: modifiers.alt,
                minWidth: 40,
                height: bottomKeyHeight
            ) { modifiers.alt.advance() }

            modifierButton(
                label: "⌘",
                accessibility: String(localized: "mirror.key.super"),
                identifier: "mirror.key.super",
                state: modifiers.superKey,
                minWidth: 36,
                height: bottomKeyHeight
            ) { modifiers.superKey.advance() }

            repeatableSpaceButton(height: bottomKeyHeight)

            HStack(spacing: 3) {
                repeatableKeyButton(symbol: "arrow.left", accessibility: String(localized: "mirror.key.left"), key: .arrowLeft, special: true, fixedWidth: 36, height: bottomKeyHeight)
                repeatableKeyButton(symbol: "arrow.down", accessibility: String(localized: "mirror.key.down"), key: .arrowDown, special: true, fixedWidth: 36, height: bottomKeyHeight)
                repeatableKeyButton(symbol: "arrow.right", accessibility: String(localized: "mirror.key.right"), key: .arrowRight, special: true, fixedWidth: 36, height: bottomKeyHeight)
            }
        }
    }

    // MARK: - Key Builders

    private func printableKeyButton(_ key: GhosttyVirtualKey, height: CGFloat) -> some View {
        let primary = shifted
            ? String(key.shiftedCharacter ?? key.unshiftedCharacter ?? " ")
            : String(key.unshiftedCharacter ?? " ")
        let secondary: String? = {
            guard !shifted, let s = key.shiftedCharacter, let u = key.unshiftedCharacter, s != u, !u.isLetter else { return nil }
            return String(s)
        }()
        return Button {
            fire(key)
        } label: {
            ZStack(alignment: .topTrailing) {
                Text(verbatim: primary)
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundStyle(keyInk)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let secondary {
                    Text(verbatim: secondary)
                        .font(.system(size: 8, weight: .regular, design: .monospaced))
                        .foregroundStyle(secondaryInk.opacity(0.65))
                        .padding(.top, 2)
                        .padding(.trailing, 3)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(keyFill, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(keyBorder, lineWidth: 0.5))
        }
        .buttonStyle(TerminalKeyCapButtonStyle())
    }

    private func keyButton(
        label: String? = nil,
        symbol: String? = nil,
        accessibility: String? = nil,
        key: GhosttyVirtualKey,
        special: Bool = false,
        accent: Bool = false,
        minWidth: CGFloat? = nil,
        height: CGFloat
    ) -> some View {
        Button {
            fire(key)
        } label: {
            Group {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                } else {
                    Text(verbatim: label ?? "")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .foregroundStyle(accent ? Color.white : keyInk)
            .frame(minWidth: minWidth, maxWidth: minWidth == nil ? .infinity : nil)
            .frame(height: height)
            .padding(.horizontal, minWidth == nil ? 2 : 0)
            .background(accent ? brandBlue : (special ? specialKeyFill : keyFill), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(keyBorder, lineWidth: 0.5))
        }
        .buttonStyle(TerminalKeyCapButtonStyle())
        .accessibilityLabel(accessibility ?? label ?? "")
    }

    private func repeatableKeyButton(
        symbol: String,
        accessibility: String,
        key: GhosttyVirtualKey,
        special: Bool,
        widthWeight: CGFloat = 1.0,
        fixedWidth: CGFloat? = nil,
        height: CGFloat
    ) -> some View {
        TerminalRepeatableKey(
            action: { fire(key) },
            content: { pressed in
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(keyInk)
                    .frame(width: fixedWidth)
                    .frame(maxWidth: fixedWidth == nil ? .infinity : nil)
                    .frame(minWidth: fixedWidth == nil ? 28 * widthWeight : nil)
                    .frame(height: height)
                    .background((special ? specialKeyFill : keyFill).opacity(pressed ? 0.65 : 1.0), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(keyBorder, lineWidth: 0.5))
                    .scaleEffect(pressed ? 0.95 : 1.0)
            }
        )
        .accessibilityLabel(accessibility)
    }

    private func repeatableSpaceButton(height: CGFloat) -> some View {
        TerminalRepeatableKey(
            action: { fire(.space) },
            content: { pressed in
                Text(verbatim: "Space")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .background(keyFill.opacity(pressed ? 0.65 : 1.0), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(keyBorder, lineWidth: 0.5))
                    .scaleEffect(pressed ? 0.98 : 1.0)
            }
        )
        .accessibilityLabel(String(localized: "mirror.key.space"))
    }

    private func modifierButton(
        label: String,
        accessibility: String,
        identifier: String,
        state: TerminalModifierLatch.State,
        minWidth: CGFloat,
        height: CGFloat,
        action: @escaping () -> Void
    ) -> some View {
        let fill: Color = switch state {
        case .off: specialKeyFill
        case .oneShot: softBlue
        case .locked: brandBlue
        }
        let ink: Color = switch state {
        case .off: keyInk
        case .oneShot: lightBlueInk
        case .locked: .white
        }
        let stroke: Color = state.isActive ? lightBlueInk.opacity(0.65) : keyBorder
        return Button {
            haptic.impactOccurred()
            action()
        } label: {
            ZStack(alignment: .topTrailing) {
                Text(verbatim: label)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if state.isLocked {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 4, height: 4)
                        .padding(4)
                }
            }
            .frame(minWidth: minWidth)
            .frame(height: height)
            .background(fill, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(stroke, lineWidth: state.isActive ? 1.0 : 0.5))
        }
        .buttonStyle(TerminalKeyCapButtonStyle())
        .accessibilityLabel(accessibility)
        .accessibilityValue(state == .locked ? String(localized: "mirror.mod.locked") : (state == .oneShot ? String(localized: "mirror.mod.active") : String(localized: "mirror.mod.off")))
        .accessibilityIdentifier(identifier)
    }

    private func fire(_ key: GhosttyVirtualKey) {
        haptic.impactOccurred()
        onKey(key)
    }

    // MARK: - Key Rows

    private static let functionKeys: [(String, GhosttyVirtualKey)] = [
        ("F1", .f1), ("F2", .f2), ("F3", .f3), ("F4", .f4),
        ("F5", .f5), ("F6", .f6), ("F7", .f7), ("F8", .f8),
        ("F9", .f9), ("F10", .f10), ("F11", .f11), ("F12", .f12)
    ]

    private static let numberKeys: [GhosttyVirtualKey] = [
        .backquote, .digit1, .digit2, .digit3, .digit4, .digit5,
        .digit6, .digit7, .digit8, .digit9, .digit0, .minus, .equal
    ]

    private static let qwertyKeys: [GhosttyVirtualKey] = [
        .q, .w, .e, .r, .t, .y, .u, .i, .o, .p, .bracketLeft, .bracketRight, .backslash
    ]

    private static let asdfKeys: [GhosttyVirtualKey] = [
        .a, .s, .d, .f, .g, .h, .j, .k, .l, .semicolon, .quote
    ]

    private static let zxcvKeys: [GhosttyVirtualKey] = [
        .z, .x, .c, .v, .b, .n, .m, .comma, .period, .slash
    ]
}

private struct TerminalKeyCapButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.65 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private struct TerminalRepeatableKey<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: (Bool) -> Content
    @State private var pressed = false
    @State private var repeatTask: Task<Void, Never>?

    var body: some View {
        content(pressed)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressed else { return }
                        pressed = true
                        action()
                        repeatTask?.cancel()
                        repeatTask = Task { @MainActor in
                            do { try await Task.sleep(for: .milliseconds(420)) } catch { return }
                            while !Task.isCancelled {
                                action()
                                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
                            }
                        }
                    }
                    .onEnded { _ in
                        pressed = false
                        repeatTask?.cancel()
                        repeatTask = nil
                    }
            )
            .onDisappear {
                pressed = false
                repeatTask?.cancel()
                repeatTask = nil
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}
