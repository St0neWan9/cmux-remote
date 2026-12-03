import SwiftUI
import UIKit
import TermRemoteCore
import TermRemoteClient
import TermRemoteGhostty

/// Full in-conversation terminal mirror powered by `libghostty-vt` with UU-Remote-style dual keyboards
/// (native iOS IME keyboard + full PC virtual keyboard).
struct ConversationTerminalMirrorView: View {
    @State private var model: ConversationTerminalMirrorModel
    @Environment(\.scenePhase) private var phase
    @State private var keyboardMode: TerminalKeyboardMode = .none
    @State private var modifiers = TerminalModifierLatch()
    @State private var fitToWidth = true
    @State private var imeComposing = false

    private let terminalSurface = Color(red: 0x14 / 255.0, green: 0x16 / 255.0, blue: 0x1B / 255.0)
    private let dockSurface = Color(red: 0x1B / 255.0, green: 0x1E / 255.0, blue: 0x25 / 255.0)
    private let pillSurface = Color(red: 0x26 / 255.0, green: 0x2A / 255.0, blue: 0x34 / 255.0)
    private let brandBlue = Color(red: 0x25 / 255.0, green: 0x63 / 255.0, blue: 0xEB / 255.0)
    private let softBlue = Color(red: 0x20 / 255.0, green: 0x3C / 255.0, blue: 0x67 / 255.0)
    private let lightBlueInk = Color(red: 0x8B / 255.0, green: 0xB4 / 255.0, blue: 0xFF / 255.0)

    init(session: SessionDescriptor, client: RemoteClient) {
        _model = State(initialValue: ConversationTerminalMirrorModel(session: session, client: client))
    }

    var body: some View {
        VStack(spacing: 0) {
            terminalViewport
            if let error = model.error {
                errorBanner(error)
            }
            controlDock
            if keyboardMode == .ime {
                imeAccessoryBar
            }
            if keyboardMode == .pcFull {
                TerminalPCKeyboardView(modifiers: $modifiers, enabled: model.allowsInput) { key in
                    dispatchPCKey(key)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(terminalSurface.ignoresSafeArea(edges: .bottom))
        .environment(\.colorScheme, .dark)
        .task(id: phase == .active) {
            guard phase == .active else { model.stop(); return }
            await model.runPolling()
        }
        .onDisappear {
            keyboardMode = .none
            modifiers.clearAll()
            model.stop()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mirror.container")
    }

    private var terminalViewport: some View {
        ZStack {
            GhosttyTerminalCanvasView(
                frame: model.frame,
                revision: model.frameRevision,
                fitToWidth: $fitToWidth,
                onTap: {
                    if keyboardMode == .none && model.allowsInput {
                        withAnimation(.easeInOut(duration: 0.18)) { keyboardMode = .ime }
                    }
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if model.loading && model.frame == nil {
                ProgressView(String(localized: "mirror.loading"))
                    .tint(.white)
                    .foregroundStyle(Color.white.opacity(0.85))
                    .padding(16)
                    .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.orange)
                .font(.caption)
            Text(message)
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.9))
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(String(localized: "chat.refresh")) {
                Task { await model.refreshNow() }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(lightBlueInk)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.18))
        .overlay(Rectangle().frame(height: 0.5).foregroundStyle(Color.red.opacity(0.35)), alignment: .top)
    }

    /// UU-Remote-style bottom toolbar: switches seamlessly between IME, Full PC Keyboard, zoom fit, paste, and collapse.
    private var controlDock: some View {
        HStack(spacing: 8) {
            if model.allowsInput {
                HStack(spacing: 4) {
                    modeSwitchButton(
                        title: String(localized: "mirror.keyboard.ime"),
                        symbol: "character.cursor.ibeam",
                        active: keyboardMode == .ime,
                        identifier: "mirror.keyboard.ime"
                    ) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            keyboardMode = keyboardMode == .ime ? .none : .ime
                        }
                    }

                    modeSwitchButton(
                        title: String(localized: "mirror.keyboard.pc"),
                        symbol: "keyboard",
                        active: keyboardMode == .pcFull,
                        identifier: "mirror.keyboard.pc"
                    ) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            keyboardMode = keyboardMode == .pcFull ? .none : .pcFull
                        }
                    }
                }
                .padding(3)
                .background(pillSurface, in: RoundedRectangle(cornerRadius: 10))
            } else {
                Label(String(localized: "mirror.read_only"), systemImage: "lock")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.7))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(pillSurface, in: Capsule())
            }

            Spacer(minLength: 4)

            if let frame = model.frame {
                Text(verbatim: "\(frame.columns)×\(frame.rows)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.55))
            }

            if model.isSending {
                ProgressView()
                    .controlSize(.mini)
                    .tint(lightBlueInk)
            }

            if model.allowsInput {
                dockIconButton(
                    symbol: "doc.on.clipboard",
                    label: String(localized: "mirror.paste"),
                    identifier: "mirror.paste"
                ) {
                    if let paste = UIPasteboard.general.string, !paste.isEmpty {
                        model.pasteText(paste)
                    }
                }
            }

            dockIconButton(
                symbol: fitToWidth ? "1.magnifyingglass" : "arrow.up.left.and.arrow.down.right",
                label: String(localized: fitToWidth ? "mirror.zoom_actual" : "mirror.zoom_fit"),
                identifier: "mirror.zoom"
            ) {
                fitToWidth.toggle()
            }

            if keyboardMode != .none {
                dockIconButton(
                    symbol: "keyboard.chevron.compact.down",
                    label: String(localized: "mirror.keyboard.hide"),
                    identifier: "mirror.keyboard.hide"
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        keyboardMode = .none
                        modifiers.clearAll()
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(dockSurface)
        .overlay(Rectangle().frame(height: 0.5).foregroundStyle(Color.white.opacity(0.10)), alignment: .top)
    }

    /// Compact IME bar + quick control/arrow keys docked directly above the native iOS IME keyboard.
    private var imeAccessoryBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                TerminalIMEInputBridge(
                    active: keyboardMode == .ime && model.allowsInput,
                    placeholder: String(localized: "mirror.ime.placeholder"),
                    onCommitText: { text in
                        let mods = modifiers.ghosttyModifiers
                        model.sendCommittedText(text, modifiers: mods)
                        if !mods.isEmpty { modifiers.consumeOneShots() }
                    },
                    onBackspace: {
                        dispatchPCKey(.backspace)
                    },
                    onEnter: {
                        dispatchPCKey(.enter)
                    },
                    onComposingChanged: { composing in
                        if imeComposing != composing { imeComposing = composing }
                    },
                    onDidResign: {
                        if keyboardMode == .ime {
                            withAnimation(.easeInOut(duration: 0.15)) { keyboardMode = .none }
                        }
                    }
                )
                .frame(height: 34)
                .padding(.horizontal, 8)
                .background(pillSurface, in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    HStack {
                        if !imeComposing {
                            Text(String(localized: "mirror.ime.placeholder"))
                                .font(.caption)
                                .foregroundStyle(Color.white.opacity(0.4))
                                .padding(.leading, 18)
                                .allowsHitTesting(false)
                        }
                        Spacer()
                    }
                )

                Button {
                    dispatchPCKey(.enter)
                } label: {
                    Image(systemName: "return")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 34)
                        .background(brandBlue, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "mirror.key.enter"))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    imeQuickKey("Esc") { dispatchPCKey(.escape) }
                    imeQuickKey("Tab") { dispatchPCKey(.tab) }
                    imeModifierChip("Ctrl", state: modifiers.control) { modifiers.control.advance() }
                    imeModifierChip("Alt", state: modifiers.alt) { modifiers.alt.advance() }
                    imeQuickKey("Ctrl+C") { model.sendVirtualKey(.c, modifiers: .control) }
                    imeQuickSymbol("arrow.left", label: String(localized: "mirror.key.left")) { dispatchPCKey(.arrowLeft) }
                    imeQuickSymbol("arrow.down", label: String(localized: "mirror.key.down")) { dispatchPCKey(.arrowDown) }
                    imeQuickSymbol("arrow.up", label: String(localized: "mirror.key.up")) { dispatchPCKey(.arrowUp) }
                    imeQuickSymbol("arrow.right", label: String(localized: "mirror.key.right")) { dispatchPCKey(.arrowRight) }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(red: 0x17 / 255.0, green: 0x1A / 255.0, blue: 0x20 / 255.0))
        .overlay(Rectangle().frame(height: 0.5).foregroundStyle(Color.white.opacity(0.08)), alignment: .top)
    }

    private func modeSwitchButton(
        title: String,
        symbol: String,
        active: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(active ? Color.white : Color.white.opacity(0.78))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(active ? brandBlue : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func dockIconButton(symbol: String, label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.88))
                .frame(width: 34, height: 34)
                .background(pillSurface, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private func imeQuickKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.white.opacity(0.9))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(pillSurface, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func imeQuickSymbol(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.9))
                .frame(width: 32, height: 30)
                .background(pillSurface, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func imeModifierChip(_ title: String, state: TerminalModifierLatch.State, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(state == .locked ? Color.white : (state == .oneShot ? lightBlueInk : Color.white.opacity(0.9)))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(state == .locked ? brandBlue : (state == .oneShot ? softBlue : pillSurface), in: RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(state.isActive ? lightBlueInk.opacity(0.65) : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func dispatchPCKey(_ key: GhosttyVirtualKey) {
        let activeMods = modifiers.ghosttyModifiers
        model.sendVirtualKey(key, modifiers: activeMods)
        if !activeMods.isEmpty {
            modifiers.consumeOneShots()
        }
    }
}
