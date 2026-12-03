import Foundation
import GhosttyVt

/// Owns a `libghostty-vt` terminal, render state, and key encoder to replay remote
/// terminal snapshots into renderable grids and encode virtual keyboard input.
public final class GhosttyTerminalEngine {
    public enum EngineError: Error, Sendable {
        case initializationFailed(Int32)
    }

    private var terminal: GhosttyTerminal?
    private var renderState: GhosttyRenderState?
    private var rowIterator: GhosttyRenderStateRowIterator?
    private var rowCells: GhosttyRenderStateRowCells?
    private var keyEncoder: GhosttyKeyEncoder?
    private var graphemeBuffer = [UInt8](repeating: 0, count: 64)
    private var currentCols: Int
    private var currentRows: Int
    private var defaultForeground: GhosttyRGB
    private var defaultBackground: GhosttyRGB
    private var defaultCursor: GhosttyRGB
    private var ansiPalette: [GhosttyRGB]
    private var basePalette: [GhosttyColorRgb] = []

    public convenience init(
        columns: Int = 80,
        rows: Int = 24,
        theme: GhosttyTerminalTheme
    ) throws {
        try self.init(
            columns: columns,
            rows: rows,
            foreground: theme.foreground,
            background: theme.background,
            cursor: theme.cursor,
            ansiPalette: theme.ansiPalette
        )
    }

    public init(
        columns: Int = 80,
        rows: Int = 24,
        foreground: GhosttyRGB = .defaultForeground,
        background: GhosttyRGB = .defaultBackground,
        cursor: GhosttyRGB = .defaultCursor,
        ansiPalette: [GhosttyRGB] = GhosttyTerminalTheme.defaultTheme.ansiPalette
    ) throws {
        let cols = Self.clampColumns(columns)
        let rws = Self.clampRows(rows)
        self.currentCols = cols
        self.currentRows = rws
        self.defaultForeground = foreground
        self.defaultBackground = background
        self.defaultCursor = cursor
        self.ansiPalette = ansiPalette

        var term: GhosttyTerminal?
        let termRes = ghostty_terminal_new(nil, &term, UInt16(cols), UInt16(rws))
        guard termRes == GHOSTTY_SUCCESS, let term else {
            throw EngineError.initializationFailed(Int32(termRes.rawValue))
        }
        self.terminal = term

        var state: GhosttyRenderState?
        let stateRes = ghostty_render_state_new(nil, &state)
        guard stateRes == GHOSTTY_SUCCESS, let state else {
            ghostty_terminal_free(term)
            self.terminal = nil
            throw EngineError.initializationFailed(Int32(stateRes.rawValue))
        }
        self.renderState = state

        var iter: GhosttyRenderStateRowIterator?
        let iterRes = ghostty_render_state_row_iterator_new(nil, &iter)
        guard iterRes == GHOSTTY_SUCCESS, let iter else {
            ghostty_render_state_free(state)
            ghostty_terminal_free(term)
            self.renderState = nil
            self.terminal = nil
            throw EngineError.initializationFailed(Int32(iterRes.rawValue))
        }
        self.rowIterator = iter

        var cells: GhosttyRenderStateRowCells?
        let cellsRes = ghostty_render_state_row_cells_new(nil, &cells)
        guard cellsRes == GHOSTTY_SUCCESS, let cells else {
            ghostty_render_state_row_iterator_free(iter)
            ghostty_render_state_free(state)
            ghostty_terminal_free(term)
            self.rowIterator = nil
            self.renderState = nil
            self.terminal = nil
            throw EngineError.initializationFailed(Int32(cellsRes.rawValue))
        }
        self.rowCells = cells

        var encoder: GhosttyKeyEncoder?
        let encRes = ghostty_key_encoder_new(nil, &encoder)
        guard encRes == GHOSTTY_SUCCESS, let encoder else {
            ghostty_render_state_row_cells_free(cells)
            ghostty_render_state_row_iterator_free(iter)
            ghostty_render_state_free(state)
            ghostty_terminal_free(term)
            self.rowCells = nil
            self.rowIterator = nil
            self.renderState = nil
            self.terminal = nil
            throw EngineError.initializationFailed(Int32(encRes.rawValue))
        }
        self.keyEncoder = encoder

        self.basePalette = Self.readDefaultPalette(from: term)
        applyDefaultColors()
        syncKeyEncoder()
    }

    /// Applies a new terminal theme (foreground, background, cursor, and 16-color ANSI palette)
    /// and returns a refreshed frame using the current terminal screen contents.
    @discardableResult
    public func setTheme(_ theme: GhosttyTerminalTheme) -> GhosttyTerminalFrame {
        self.defaultForeground = theme.foreground
        self.defaultBackground = theme.background
        self.defaultCursor = theme.cursor
        self.ansiPalette = theme.ansiPalette
        applyDefaultColors()
        return captureFrame()
    }

    deinit {
        if let keyEncoder { ghostty_key_encoder_free(keyEncoder) }
        if let rowCells { ghostty_render_state_row_cells_free(rowCells) }
        if let rowIterator { ghostty_render_state_row_iterator_free(rowIterator) }
        if let renderState { ghostty_render_state_free(renderState) }
        if let terminal { ghostty_terminal_free(terminal) }
    }

    /// Resets the terminal to the reported dimensions, replays a full snapshot, and returns the rendered frame.
    public func loadSnapshot(columns: Int, rows: Int, vt: Data?, fallbackText: String) -> GhosttyTerminalFrame {
        guard let terminal else { return emptyFrame() }
        let targetCols = Self.clampColumns(columns > 0 ? columns : currentCols)
        let targetRows = Self.clampRows(rows > 0 ? rows : currentRows)

        ghostty_terminal_reset(terminal)
        if targetCols != currentCols || targetRows != currentRows {
            _ = ghostty_terminal_resize(terminal, UInt16(targetCols), UInt16(targetRows), 8, 16)
            currentCols = targetCols
            currentRows = targetRows
        }
        applyDefaultColors()

        if let vt, !vt.isEmpty {
            let normalized = Self.normalizeVTLineEndingsIfNeeded(vt)
            normalized.withUnsafeBytes { raw in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                ghostty_terminal_vt_write(terminal, base, raw.count)
            }
        } else if !fallbackText.isEmpty {
            let normalized = fallbackText
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\n", with: "\r\n")
            let data = Data(normalized.utf8)
            data.withUnsafeBytes { raw in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                ghostty_terminal_vt_write(terminal, base, raw.count)
            }
        }

        syncKeyEncoder()
        return captureFrame()
    }

    /// Feeds incremental VT bytes into the current terminal state and returns the updated frame.
    public func writeVT(_ data: Data) -> GhosttyTerminalFrame {
        guard let terminal else { return emptyFrame() }
        if !data.isEmpty {
            data.withUnsafeBytes { raw in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                ghostty_terminal_vt_write(terminal, base, raw.count)
            }
        }
        syncKeyEncoder()
        return captureFrame()
    }

    /// Encodes a virtual keyboard key press into terminal input bytes using `libghostty-vt`'s key encoder.
    public func encodeKey(_ key: GhosttyVirtualKey, modifiers: GhosttyKeyModifiers = []) -> Data? {
        guard let keyEncoder else { return nil }
        var event: GhosttyKeyEvent?
        guard ghostty_key_event_new(nil, &event) == GHOSTTY_SUCCESS, let event else { return nil }
        defer { ghostty_key_event_free(event) }

        _ = ghostty_key_event_set_action(event, GHOSTTY_KEY_ACTION_PRESS)
        _ = ghostty_key_event_set_key(event, key.cKey)
        _ = ghostty_key_event_set_mods(event, modifiers.rawValue)

        let shiftActive = modifiers.contains(.shift) || modifiers.contains(.capsLock)
        if let unshifted = key.unshiftedCharacter, let scalar = unshifted.unicodeScalars.first {
            _ = ghostty_key_event_set_unshifted_codepoint(event, scalar.value)
        }

        // Only supply printable UTF-8 text when neither Ctrl nor Super modifies the key.
        // Ghostty's key encoder expects unmodified or Shift-shifted text and derives Ctrl/Alt sequences itself.
        let textString: String
        if !modifiers.contains(.control) && !modifiers.contains(.superKey) {
            if let char = shiftActive ? (key.shiftedCharacter ?? key.unshiftedCharacter) : key.unshiftedCharacter {
                textString = String(char)
            } else {
                textString = ""
            }
        } else {
            textString = ""
        }

        if shiftActive && key.shiftedCharacter != nil && !modifiers.contains(.control) && !modifiers.contains(.alt) && !modifiers.contains(.superKey) {
            _ = ghostty_key_event_set_consumed_mods(event, UInt16(GHOSTTY_MODS_SHIFT))
        }

        let utf8Bytes = Array(textString.utf8)
        return utf8Bytes.withUnsafeBufferPointer { textPtr in
            if !textPtr.isEmpty {
                let gs = GhosttyString(ptr: textPtr.baseAddress, len: textPtr.count)
                _ = ghostty_key_event_set_utf8(event, gs)
            }
            var out = [UInt8](repeating: 0, count: 128)
            var written = 0
            let res = out.withUnsafeMutableBufferPointer { buf in
                ghostty_key_encoder_encode(keyEncoder, event, buf.baseAddress, buf.count, &written)
            }
            if res == GHOSTTY_SUCCESS {
                guard written > 0 else { return nil }
                return Data(out.prefix(written))
            }
            if res == GHOSTTY_OUT_OF_SPACE, written > 0 {
                var grown = [UInt8](repeating: 0, count: written)
                var finalWritten = 0
                let retry = grown.withUnsafeMutableBufferPointer { buf in
                    ghostty_key_encoder_encode(keyEncoder, event, buf.baseAddress, buf.count, &finalWritten)
                }
                guard retry == GHOSTTY_SUCCESS, finalWritten > 0 else { return nil }
                return Data(grown.prefix(finalWritten))
            }
            return nil
        }
    }

    /// Encodes clipboard text for terminal pasting using `libghostty-vt`'s paste encoder.
    public func encodePaste(_ text: String) -> Data? {
        guard !text.isEmpty else { return nil }
        let bracketed = isBracketedPasteEnabled()
        var mutable = Array(text.utf8).map { CChar(bitPattern: $0) }
        var needed = 0
        let probe = mutable.withUnsafeMutableBufferPointer { ptr in
            ghostty_paste_encode(ptr.baseAddress, ptr.count, bracketed, nil, 0, &needed)
        }
        guard (probe == GHOSTTY_OUT_OF_SPACE || probe == GHOSTTY_SUCCESS), needed > 0 else { return nil }
        var output = [UInt8](repeating: 0, count: needed)
        var written = 0
        let res = mutable.withUnsafeMutableBufferPointer { ptr in
            output.withUnsafeMutableBufferPointer { outPtr in
                ghostty_paste_encode(ptr.baseAddress, ptr.count, bracketed, outPtr.baseAddress, outPtr.count, &written)
            }
        }
        guard res == GHOSTTY_SUCCESS, written > 0 else { return nil }
        return Data(output.prefix(written))
    }

    /// Reads the current bracketed paste mode (DEC mode 2004) from the terminal.
    public func isBracketedPasteEnabled() -> Bool {
        guard let terminal else { return false }
        var config = GhosttyTerminalModeConfig(mode: ghostty_mode_new(2004, false), value: false)
        guard ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_MODE, &config) == GHOSTTY_SUCCESS else {
            return false
        }
        return config.value
    }

    private func applyDefaultColors() {
        guard let terminal else { return }
        var fg = GhosttyColorRgb(r: defaultForeground.r, g: defaultForeground.g, b: defaultForeground.b)
        var bg = GhosttyColorRgb(r: defaultBackground.r, g: defaultBackground.g, b: defaultBackground.b)
        var cur = GhosttyColorRgb(r: defaultCursor.r, g: defaultCursor.g, b: defaultCursor.b)
        _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &fg)
        _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &bg)
        _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &cur)
        if basePalette.count == 256, ansiPalette.count >= 16 {
            var full = basePalette
            for i in 0..<16 {
                let c = ansiPalette[i]
                full[i] = GhosttyColorRgb(r: c.r, g: c.g, b: c.b)
            }
            full.withUnsafeMutableBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_COLOR_PALETTE, base)
            }
        }
    }

    private static func readDefaultPalette(from terminal: GhosttyTerminal) -> [GhosttyColorRgb] {
        var palette = [GhosttyColorRgb](repeating: GhosttyColorRgb(r: 0, g: 0, b: 0), count: 256)
        let ok = palette.withUnsafeMutableBufferPointer { buf -> Bool in
            guard let base = buf.baseAddress else { return false }
            return ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_COLOR_PALETTE_DEFAULT, base) == GHOSTTY_SUCCESS
        }
        return ok ? palette : []
    }

    private func syncKeyEncoder() {
        guard let keyEncoder, let terminal else { return }
        _ = ghostty_key_encoder_set_from_terminal(keyEncoder, terminal)
        var altEsc = true
        _ = ghostty_key_encoder_set(keyEncoder, GHOSTTY_KEY_ENCODER_OPT_ALT_ESC_PREFIX, &altEsc)
        var optAsAlt = GHOSTTY_OPTION_AS_ALT_TRUE
        _ = ghostty_key_encoder_set(keyEncoder, GHOSTTY_KEY_ENCODER_OPT_MACOS_OPTION_AS_ALT, &optAsAlt)
    }

    private func captureFrame() -> GhosttyTerminalFrame {
        guard let terminal, let renderState, var rowIter = rowIterator, var cells = rowCells else {
            return emptyFrame()
        }
        guard ghostty_render_state_update(renderState, terminal) == GHOSTTY_SUCCESS else {
            return emptyFrame()
        }
        defer { _ = ghostty_render_state_clean(renderState) }

        var cols: UInt16 = UInt16(currentCols)
        var rows: UInt16 = UInt16(currentRows)
        _ = ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_COLS, &cols)
        _ = ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_ROWS, &rows)

        var colors = GhosttyRenderStateColors()
        ghostty_sized_init(&colors, MemoryLayout<GhosttyRenderStateColors>.size)
        let gotColors = ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors) == GHOSTTY_SUCCESS
        let defFg = gotColors ? GhosttyRGB(r: colors.foreground.r, g: colors.foreground.g, b: colors.foreground.b) : defaultForeground
        let defBg = gotColors ? GhosttyRGB(r: colors.background.r, g: colors.background.g, b: colors.background.b) : defaultBackground
        let curColor: GhosttyRGB? = (gotColors && colors.cursor_has_value)
            ? GhosttyRGB(r: colors.cursor.r, g: colors.cursor.g, b: colors.cursor.b)
            : defaultCursor

        var cursor = GhosttyRenderStateCursor()
        ghostty_sized_init(&cursor, MemoryLayout<GhosttyRenderStateCursor>.size)
        let gotCursor = ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor) == GHOSTTY_SUCCESS
        let cursorVisible = gotCursor && cursor.visible && cursor.viewport_has_value
        let cursorX: Int? = cursorVisible ? Int(cursor.viewport_x) : nil
        let cursorY: Int? = cursorVisible ? Int(cursor.viewport_y) : nil
        let cursorShape = GhosttyCursorShape(rawValue: UInt8(clamping: cursor.visual_style.rawValue)) ?? .block

        var activeScreen = GHOSTTY_TERMINAL_SCREEN_PRIMARY
        _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &activeScreen)
        let bracketedPaste = isBracketedPasteEnabled()

        var grid: [[GhosttyTerminalCell]] = []
        grid.reserveCapacity(Int(rows))

        guard ghostty_render_state_get(renderState, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &rowIter) == GHOSTTY_SUCCESS else {
            return emptyFrame()
        }

        while ghostty_render_state_row_iterator_next(rowIter) {
            var rowList: [GhosttyTerminalCell] = []
            rowList.reserveCapacity(Int(cols))
            guard ghostty_render_state_row_get(rowIter, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &cells) == GHOSTTY_SUCCESS else {
                grid.append(rowList)
                continue
            }
            while ghostty_render_state_row_cells_next(cells) {
                rowList.append(readCell(cells: cells, defaultFg: defFg, defaultBg: defBg, colors: colors))
            }
            grid.append(rowList)
        }

        return GhosttyTerminalFrame(
            columns: Int(cols),
            rows: Int(rows),
            defaultForeground: defFg,
            defaultBackground: defBg,
            cursorColor: curColor,
            cursorVisible: cursorVisible,
            cursorX: cursorX,
            cursorY: cursorY,
            cursorShape: cursorShape,
            cursorWideTail: gotCursor && cursor.wide_tail,
            grid: grid,
            isAlternateScreen: activeScreen == GHOSTTY_TERMINAL_SCREEN_ALTERNATE,
            bracketedPaste: bracketedPaste
        )
    }

    private func readCell(
        cells: GhosttyRenderStateRowCells,
        defaultFg: GhosttyRGB,
        defaultBg: GhosttyRGB,
        colors: GhosttyRenderStateColors
    ) -> GhosttyTerminalCell {
        var rawCell: GhosttyCell = 0
        var width: UInt8 = 1
        if ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &rawCell) == GHOSTTY_SUCCESS {
            var wide = GHOSTTY_CELL_WIDE_NARROW
            if ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_WIDE, &wide) == GHOSTTY_SUCCESS {
                switch wide {
                case GHOSTTY_CELL_WIDE_WIDE: width = 2
                case GHOSTTY_CELL_WIDE_SPACER_TAIL, GHOSTTY_CELL_WIDE_SPACER_HEAD: width = 0
                default: width = 1
                }
            }
        }

        var fgRgb = GhosttyColorRgb(r: defaultFg.r, g: defaultFg.g, b: defaultFg.b)
        let fgResult = ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &fgRgb)
        let fg = fgResult == GHOSTTY_SUCCESS ? GhosttyRGB(r: fgRgb.r, g: fgRgb.g, b: fgRgb.b) : defaultFg

        var bgRgb = GhosttyColorRgb(r: defaultBg.r, g: defaultBg.g, b: defaultBg.b)
        let bgResult = ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &bgRgb)
        let hasBg = bgResult == GHOSTTY_SUCCESS
        let bg = hasBg ? GhosttyRGB(r: bgRgb.r, g: bgRgb.g, b: bgRgb.b) : defaultBg

        var hasStyling = false
        _ = ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_HAS_STYLING, &hasStyling)

        var isBold = false
        var isItalic = false
        var isFaint = false
        var isInverse = false
        var isInvisible = false
        var isStrikethrough = false
        var isOverline = false
        var underlineStyle: UInt8 = 0
        var underlineColor: GhosttyRGB?

        if hasStyling {
            var style = GhosttyStyle()
            if ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style) == GHOSTTY_SUCCESS {
                // Frozen GhosttyStyleFlags bit layout from ghostty/vt/style.h (cast macros are not imported by Swift).
                let flags = style.flags
                isBold = (flags & (1 << 0)) != 0
                isItalic = (flags & (1 << 1)) != 0
                isFaint = (flags & (1 << 2)) != 0
                isInverse = (flags & (1 << 4)) != 0
                isInvisible = (flags & (1 << 5)) != 0
                isStrikethrough = (flags & (1 << 6)) != 0
                isOverline = (flags & (1 << 7)) != 0
                underlineStyle = UInt8((flags >> 8) & 0x7)

                if style.underline_color.tag == UInt8(GHOSTTY_STYLE_COLOR_RGB.rawValue) {
                    let c = style.underline_color.value.rgb
                    underlineColor = GhosttyRGB(r: c.r, g: c.g, b: c.b)
                } else if style.underline_color.tag == UInt8(GHOSTTY_STYLE_COLOR_PALETTE.rawValue) {
                    let idx = Int(style.underline_color.value.palette)
                    let c = withUnsafePointer(to: colors.palette) { ptr in
                        ptr.withMemoryRebound(to: GhosttyColorRgb.self, capacity: 256) { $0[idx] }
                    }
                    underlineColor = GhosttyRGB(r: c.r, g: c.g, b: c.b)
                }
            }
        }

        let text = width == 0 ? "" : readGraphemeUTF8(cells: cells)
        return GhosttyTerminalCell(
            text: text,
            width: width,
            foreground: fg,
            background: bg,
            hasExplicitBackground: hasBg,
            underlineColor: underlineColor,
            isBold: isBold,
            isItalic: isItalic,
            isFaint: isFaint,
            isInverse: isInverse,
            isInvisible: isInvisible,
            isStrikethrough: isStrikethrough,
            isOverline: isOverline,
            underlineStyle: underlineStyle
        )
    }

    private func readGraphemeUTF8(cells: GhosttyRenderStateRowCells) -> String {
        var needed = 0
        let first: GhosttyResult = graphemeBuffer.withUnsafeMutableBufferPointer { buf in
            var gb = GhosttyBuffer(ptr: buf.baseAddress, cap: buf.count, len: 0)
            let res = ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &gb)
            needed = gb.len
            return res
        }
        if first == GHOSTTY_SUCCESS {
            guard needed > 0 else { return "" }
            return String(decoding: graphemeBuffer[0..<needed], as: UTF8.self)
        }
        if first == GHOSTTY_OUT_OF_SPACE, needed > 0, needed <= 4096 {
            graphemeBuffer = [UInt8](repeating: 0, count: needed)
            var written = 0
            let retry: GhosttyResult = graphemeBuffer.withUnsafeMutableBufferPointer { buf in
                var gb = GhosttyBuffer(ptr: buf.baseAddress, cap: buf.count, len: 0)
                let res = ghostty_render_state_row_cells_get(cells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &gb)
                written = gb.len
                return res
            }
            if retry == GHOSTTY_SUCCESS, written > 0 {
                return String(decoding: graphemeBuffer[0..<written], as: UTF8.self)
            }
        }
        return ""
    }

    private func emptyFrame() -> GhosttyTerminalFrame {
        GhosttyTerminalFrame(
            columns: currentCols,
            rows: currentRows,
            defaultForeground: defaultForeground,
            defaultBackground: defaultBackground,
            cursorColor: defaultCursor,
            cursorVisible: false,
            cursorX: nil,
            cursorY: nil,
            cursorShape: .block,
            cursorWideTail: false,
            grid: [],
            isAlternateScreen: false,
            bracketedPaste: false
        )
    }

    /// Some providers (such as Rex's `format: "vt"`) emit `\n`-delimited lines without `\r` or CUP positioning.
    /// When a replay contains `\n` and no `\r` and no cursor-position (`H`/`f`) escape, expand `\n` to `\r\n`
    /// so every row starts cleanly at column 0 without stair-stepping.
    private static func normalizeVTLineEndingsIfNeeded(_ data: Data) -> Data {
        guard data.contains(0x0A), !data.contains(0x0D) else { return data }
        // If the stream uses explicit cursor positioning (ESC[...H or ESC[...f), keep bytes untouched.
        let bytes = Array(data)
        var i = 0
        while i + 2 < bytes.count {
            if bytes[i] == 0x1B && bytes[i + 1] == 0x5B { // ESC [
                var j = i + 2
                while j < bytes.count && (bytes[j] >= 0x20 && bytes[j] <= 0x3F) { j += 1 }
                if j < bytes.count && (bytes[j] == 0x48 || bytes[j] == 0x66) { // 'H' or 'f'
                    return data
                }
                i = j
            }
            i += 1
        }
        var out = Data()
        out.reserveCapacity(data.count + 64)
        for byte in bytes {
            if byte == 0x0A { out.append(0x0D) }
            out.append(byte)
        }
        return out
    }

    private static func clampColumns(_ value: Int) -> Int {
        min(max(value, 1), 500)
    }

    private static func clampRows(_ value: Int) -> Int {
        min(max(value, 1), 200)
    }
}
