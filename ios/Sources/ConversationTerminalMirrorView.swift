import SwiftUI
import UIKit
import TermRemoteCore
import TermRemoteClient
import TermRemoteGhostty

/// Full in-conversation terminal mirror powered by `libghostty-vt` with selectable light/dark themes
/// and UU-Remote-style dual keyboards (native iOS IME keyboard + full PC virtual keyboard).
struct ConversationTerminalMirrorView: View {
    @State private var model: ConversationTerminalMirrorModel
    @Bindable var themeStore: TerminalThemeStore
    @Binding var headerVisible: Bool
    let onHideHeader: () -> Void

    @Environment(\.scenePhase) private var phase
    @State private var keyboardMode: TerminalKeyboardMode = .none
    @State private var modifiers = TerminalModifierLatch()
    @State private var fitToWidth = true
    @State private var composingText = ""
    @State private var imeFocusTrigger = 0
    @State private var scrollToBottomTrigger = 0
    @State private var viewportColumns = 44
    @State private var displayRevision = 0
    @State private var showingStyleSheet = false

    private let reflowEngine = GhosttyMobileReflow()
    private var palette: TerminalChromePalette { TerminalChromePalette(theme: themeStore.theme) }

    private var displayedFrame: GhosttyTerminalFrame? {
        guard let raw = model.frame else { return nil }
        guard themeStore.reflowEnabled else { return raw }
        return reflowEngine.reflow(raw, targetColumns: viewportColumns)
    }

    init(
        session: SessionDescriptor,
        client: RemoteClient,
        themeStore: TerminalThemeStore,
        headerVisible: Binding<Bool>,
        onHideHeader: @escaping () -> Void = {}
    ) {
        self.themeStore = themeStore
        _headerVisible = headerVisible
        self.onHideHeader = onHideHeader
        _model = State(initialValue: ConversationTerminalMirrorModel(session: session, client: client, theme: themeStore.theme))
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
                TerminalPCKeyboardView(modifiers: $modifiers, palette: palette, enabled: model.allowsInput) { key in
                    dispatchPCKey(key)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(palette.terminalSurface.ignoresSafeArea())
        .environment(\.colorScheme, palette.colorScheme)
        .task(id: phase == .active) {
            guard phase == .active else { model.stop(); return }
            await model.runPolling()
        }
        .onChange(of: themeStore.theme) { _, next in
            model.applyTheme(next)
            displayRevision &+= 1
        }
        .onChange(of: themeStore.reflowEnabled) { _, _ in
            displayRevision &+= 1
        }
        .onChange(of: themeStore.fontSize) { _, _ in
            displayRevision &+= 1
        }
        .onChange(of: viewportColumns) { _, _ in
            if themeStore.reflowEnabled { displayRevision &+= 1 }
        }
        .onChange(of: keyboardMode) { _, mode in
            if mode != .none {
                if headerVisible { onHideHeader() }
                scrollToBottomTrigger &+= 1
            } else {
                composingText = ""
            }
        }
        .onDisappear {
            keyboardMode = .none
            composingText = ""
            modifiers.clearAll()
            model.stop()
        }
        .sheet(isPresented: $showingStyleSheet) {
            TerminalStyleSheet(themeStore: themeStore)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mirror.container")
    }

    private var terminalViewport: some View {
        ZStack {
            if model.allowsInput {
                TerminalIMEInputBridge(
                    active: keyboardMode == .ime && model.allowsInput,
                    focusTrigger: imeFocusTrigger,
                    isDark: palette.isDark,
                    accessibilityLabelText: String(localized: "mirror.ime.placeholder"),
                    onCommitText: { text in
                        let mods = modifiers.ghosttyModifiers
                        model.sendCommittedText(text, modifiers: mods)
                        if !mods.isEmpty { modifiers.consumeOneShots() }
                        scrollToBottomTrigger &+= 1
                    },
                    onBackspace: {
                        dispatchPCKey(.backspace)
                    },
                    onEnter: {
                        dispatchPCKey(.enter)
                    },
                    onHardwareKey: { key, mods in
                        model.sendVirtualKey(key, modifiers: mods)
                        scrollToBottomTrigger &+= 1
                    },
                    onPasteText: { text in
                        model.pasteText(text)
                        scrollToBottomTrigger &+= 1
                    },
                    onComposingTextChanged: { text in
                        if composingText != text { composingText = text }
                    },
                    onDidResign: {
                        if keyboardMode == .ime {
                            withAnimation(.easeInOut(duration: 0.15)) { keyboardMode = .none }
                        }
                    }
                )
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .accessibilityIdentifier("mirror.ime.responder")
            }

            GhosttyTerminalCanvasView(
                frame: displayedFrame,
                revision: model.frameRevision &+ displayRevision,
                fallbackBackground: themeStore.theme.background,
                isDark: palette.isDark,
                fontSize: CGFloat(themeStore.fontSize),
                reflowMode: themeStore.reflowEnabled,
                composingText: composingText,
                predictedText: model.predictedText,
                pendingBackspaces: model.pendingBackspaces,
                scrollToBottomTrigger: scrollToBottomTrigger,
                fitToWidth: $fitToWidth,
                onViewportColumnsChanged: { cols in
                    if cols != viewportColumns {
                        viewportColumns = cols
                    }
                },
                onTap: {
                    if headerVisible {
                        onHideHeader()
                    } else if model.allowsInput {
                        if keyboardMode == .none {
                            withAnimation(.easeInOut(duration: 0.18)) { keyboardMode = .ime }
                        } else if keyboardMode == .ime {
                            imeFocusTrigger &+= 1
                            scrollToBottomTrigger &+= 1
                        }
                    }
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if model.loading && model.frame == nil {
                ProgressView(String(localized: "mirror.loading"))
                    .tint(palette.primaryInk)
                    .foregroundStyle(palette.primaryInk)
                    .padding(16)
                    .background(palette.dockSurface.opacity(0.92), in: RoundedRectangle(cornerRadius: 12))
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
                .foregroundStyle(palette.primaryInk)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(String(localized: "chat.refresh")) {
                Task { await model.refreshNow() }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(palette.accentInk)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.red.opacity(palette.isDark ? 0.18 : 0.10))
        .overlay(Rectangle().frame(height: 0.5).foregroundStyle(Color.red.opacity(0.32)), alignment: .top)
    }

    /// UU-Remote-style bottom toolbar: switches between IME, Full PC Keyboard, theme, paste, zoom, and collapse.
    private var controlDock: some View {
        HStack(spacing: 7) {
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
                .background(palette.pillSurface, in: RoundedRectangle(cornerRadius: 10))
            } else {
                Label(String(localized: "mirror.read_only"), systemImage: "lock")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(palette.pillSurface, in: Capsule())
            }

            Spacer(minLength: 2)

            if keyboardMode == .none, let frame = model.frame {
                Text(verbatim: "\(frame.columns)×\(frame.rows)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            if model.isSending {
                ProgressView()
                    .controlSize(.mini)
                    .tint(palette.accentInk)
            }

            themeMenuButton

            dockIconButton(
                symbol: themeStore.reflowEnabled ? "text.alignleft" : "rectangle.grid.2x2",
                label: String(localized: themeStore.reflowEnabled ? "mirror.layout.raw" : "mirror.layout.reflow"),
                identifier: "mirror.layout"
            ) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    themeStore.reflowEnabled.toggle()
                }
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

            if !themeStore.reflowEnabled {
                dockIconButton(
                    symbol: fitToWidth ? "1.magnifyingglass" : "arrow.up.left.and.arrow.down.right",
                    label: String(localized: fitToWidth ? "mirror.zoom_actual" : "mirror.zoom_fit"),
                    identifier: "mirror.zoom"
                ) {
                    fitToWidth.toggle()
                }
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
        .background(palette.dockSurface)
        .overlay(Rectangle().frame(height: 0.5).foregroundStyle(palette.dividerHairline), alignment: .top)
    }

    private var themeMenuButton: some View {
        dockIconButton(
            symbol: "paintpalette",
            label: String(localized: "mirror.theme"),
            identifier: "mirror.theme"
        ) {
            showingStyleSheet = true
        }
    }

    /// Compact quick-key strip docked directly above the native iOS keyboard while typing straight into the terminal.
    private var imeAccessoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                imeQuickKey("Esc") { dispatchPCKey(.escape) }
                imeQuickKey("Tab") { dispatchPCKey(.tab) }
                imeModifierChip("Ctrl", state: modifiers.control) { modifiers.control.advance() }
                imeModifierChip("Alt", state: modifiers.alt) { modifiers.alt.advance() }
                imeQuickKey("Ctrl+C") {
                    model.sendVirtualKey(.c, modifiers: .control)
                    scrollToBottomTrigger &+= 1
                }
                imeQuickSymbol("arrow.left", label: String(localized: "mirror.key.left")) { dispatchPCKey(.arrowLeft) }
                imeQuickSymbol("arrow.down", label: String(localized: "mirror.key.down")) { dispatchPCKey(.arrowDown) }
                imeQuickSymbol("arrow.up", label: String(localized: "mirror.key.up")) { dispatchPCKey(.arrowUp) }
                imeQuickSymbol("arrow.right", label: String(localized: "mirror.key.right")) { dispatchPCKey(.arrowRight) }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(palette.imeBarSurface)
        .overlay(Rectangle().frame(height: 0.5).foregroundStyle(palette.dividerHairline), alignment: .top)
    }

    private func modeSwitchButton(
        title: String,
        symbol: String,
        active: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(active ? Color.white : palette.primaryInk.opacity(0.82))
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(active ? palette.brandBlue : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func dockIconButton(symbol: String, label: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.primaryInk)
                .frame(width: 34, height: 34)
                .background(palette.pillSurface, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private func imeQuickKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(palette.primaryInk)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(palette.pillSurface, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func imeQuickSymbol(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.primaryInk)
                .frame(width: 32, height: 30)
                .background(palette.pillSurface, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func imeModifierChip(_ title: String, state: TerminalModifierLatch.State, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(state == .locked ? Color.white : (state == .oneShot ? palette.accentInk : palette.primaryInk))
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(state == .locked ? palette.brandBlue : (state == .oneShot ? palette.softBlue : palette.pillSurface), in: RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(state.isActive ? palette.accentInk.opacity(0.65) : Color.clear, lineWidth: 1)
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
        scrollToBottomTrigger &+= 1
    }
}
