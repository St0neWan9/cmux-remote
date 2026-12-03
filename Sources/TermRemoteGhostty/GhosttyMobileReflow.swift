import Foundation

/// Reflows a wide desktop `GhosttyTerminalFrame` (e.g., 120–236 columns from Claude Code or Antigravity)
/// into a mobile viewport column width while preserving colors, styles, CJK wide characters, dividers,
/// composer box frames, split status bars, and exact cursor coordinates.
public struct GhosttyMobileReflow: Sendable {
    public init() {}

    public func reflow(_ frame: GhosttyTerminalFrame, targetColumns rawTarget: Int) -> GhosttyTerminalFrame {
        let targetCols = min(max(rawTarget, 20), 500)
        guard !frame.grid.isEmpty else { return frame }

        // Find last row with visible content (or the active cursor row) so trailing empty viewport space is trimmed.
        var lastUsefulRow = -1
        for (idx, row) in frame.grid.enumerated() {
            if rowHasVisibleContent(row) || (frame.cursorVisible && frame.cursorY == idx) {
                lastUsefulRow = idx
            }
        }
        guard lastUsefulRow >= 0 else { return frame }

        // Resolve TUI composer cursor when a cursor-less VT dump (like Rex `format: "vt"`)
        // leaves the hardware cursor parked on the bottom status bar instead of the `>` / `❯` input box.
        let resolvedCursor = resolveComposerCursor(in: frame, lastUsefulRow: lastUsefulRow)

        var outputRows: [[GhosttyTerminalCell]] = []
        outputRows.reserveCapacity(lastUsefulRow + 12)
        var mappedCursorX: Int?
        var mappedCursorY: Int?

        for rowIdx in 0...lastUsefulRow {
            let sourceRow = frame.grid[rowIdx]
            let cursorCol: Int? = (resolvedCursor.visible && resolvedCursor.y == rowIdx) ? resolvedCursor.x : nil

            let trimmed = trimTrailingBlank(sourceRow, preservingThroughCol: cursorCol, defaultBg: frame.defaultBackground)
            if trimmed.isEmpty {
                if let cursorCol {
                    mappedCursorY = outputRows.count
                    mappedCursorX = min(cursorCol, max(0, targetCols - 1))
                }
                outputRows.append([])
                continue
            }

            // 1. Full-width horizontal divider (Antigravity `────...────`, Claude Code `────...────`, `════`).
            if let dashTemplate = fullWidthDividerTemplate(trimmed) {
                if let cursorCol {
                    mappedCursorY = outputRows.count
                    mappedCursorX = min(cursorCol, max(0, targetCols - 1))
                }
                outputRows.append(Array(repeating: dashTemplate, count: targetCols))
                continue
            }

            // 2. Claude Code rounded/box composer borders (`╭───...───╮`, `╰───...───╯`, `┌───...───┐`, `└───...───┘`).
            if let box = boxBorderTemplate(trimmed) {
                if let cursorCol {
                    mappedCursorY = outputRows.count
                    mappedCursorX = min(cursorCol, max(0, targetCols - 1))
                }
                var line: [GhosttyTerminalCell] = [box.left]
                if targetCols > 2 {
                    line.append(contentsOf: repeatElement(box.fill, count: targetCols - 2))
                }
                if targetCols >= 2 {
                    line.append(box.right)
                }
                outputRows.append(line)
                continue
            }

            // 3. Claude Code framed/scrollbar interior lines (`│ ... │` or far-right `│`) — strip right border & shaded padding.
            let prepared = stripTrailingBoxPipeIfNeeded(
                trimmed,
                sourceColumns: frame.columns,
                targetColumns: targetCols,
                cursorCol: cursorCol,
                defaultBg: frame.defaultBackground
            )
            if prepared.isEmpty {
                if let cursorCol {
                    mappedCursorY = outputRows.count
                    mappedCursorX = min(cursorCol, max(0, targetCols - 1))
                }
                outputRows.append([])
                continue
            }

            // 4. Split left/right status bar (e.g., `? for shortcuts        auto · Gemini 4 Neon · high`).
            // Always keep split status bars on ONE clean line: shrink gap down to 1 space, and if still
            // slightly over `targetCols`, ellipsize the left hint so the right model/mode status stays intact.
            if let split = splitStatusSegments(prepared, defaultBg: frame.defaultBackground) {
                let leftWidth = visualWidth(split.left)
                let rightWidth = visualWidth(split.right)
                let cursorInRight: Int? = {
                    guard let cursorCol, cursorCol >= split.rightStart else { return nil }
                    return cursorCol - split.rightStart
                }()
                let cursorInLeft: Int? = {
                    guard let cursorCol, cursorCol < split.rightStart else { return nil }
                    return min(cursorCol, max(0, split.left.count - 1))
                }()
                if leftWidth + rightWidth + 1 <= targetCols {
                    var combined = split.left
                    let gap = targetCols - leftWidth - rightWidth
                    combined.append(contentsOf: repeatElement(blankCell(frame), count: gap))
                    combined.append(contentsOf: split.right)
                    if let cursorInRight {
                        mappedCursorY = outputRows.count
                        mappedCursorX = min(targetCols - 1, leftWidth + gap + cursorInRight)
                    } else if let cursorInLeft {
                        mappedCursorY = outputRows.count
                        mappedCursorX = min(targetCols - 1, cursorInLeft)
                    }
                    outputRows.append(combined)
                } else if rightWidth + 4 <= targetCols {
                    let leftBudget = targetCols - rightWidth - 1
                    let fittedLeft = ellipsized(split.left, maxWidth: leftBudget)
                    let fittedLeftWidth = visualWidth(fittedLeft)
                    let gap = max(1, targetCols - fittedLeftWidth - rightWidth)
                    var combined = fittedLeft
                    combined.append(contentsOf: repeatElement(blankCell(frame), count: gap))
                    combined.append(contentsOf: split.right)
                    if let cursorInRight {
                        mappedCursorY = outputRows.count
                        mappedCursorX = min(targetCols - 1, fittedLeftWidth + gap + cursorInRight)
                    } else if let cursorInLeft {
                        mappedCursorY = outputRows.count
                        mappedCursorX = min(max(0, fittedLeftWidth - 1), cursorInLeft)
                    }
                    outputRows.append(combined)
                } else {
                    let fittedRight = rightWidth <= targetCols ? split.right : ellipsized(split.right, maxWidth: targetCols)
                    let fittedRightWidth = visualWidth(fittedRight)
                    let lead = max(0, targetCols - fittedRightWidth)
                    var line: [GhosttyTerminalCell] = []
                    if lead > 0 { line.append(contentsOf: repeatElement(blankCell(frame), count: lead)) }
                    line.append(contentsOf: fittedRight)
                    if let cursorInRight {
                        mappedCursorY = outputRows.count
                        mappedCursorX = min(targetCols - 1, lead + cursorInRight)
                    } else if cursorInLeft != nil {
                        mappedCursorY = outputRows.count
                        mappedCursorX = 0
                    }
                    outputRows.append(line)
                }
                continue
            }

            // 5. General soft-wrap preserving colors, badges, wide CJK chars, and exact cursor position.
            appendWrapped(prepared, targetCols: targetCols, cursorCol: cursorCol, into: &outputRows, mappedX: &mappedCursorX, mappedY: &mappedCursorY)
        }

        return GhosttyTerminalFrame(
            columns: targetCols,
            rows: max(1, outputRows.count),
            defaultForeground: frame.defaultForeground,
            defaultBackground: frame.defaultBackground,
            cursorColor: frame.cursorColor,
            cursorVisible: resolvedCursor.visible && mappedCursorX != nil && mappedCursorY != nil,
            cursorX: mappedCursorX,
            cursorY: mappedCursorY,
            cursorShape: frame.cursorShape,
            cursorWideTail: frame.cursorWideTail,
            grid: outputRows,
            isAlternateScreen: frame.isAlternateScreen,
            bracketedPaste: frame.bracketedPaste
        )
    }

    private func appendWrapped(
        _ cells: [GhosttyTerminalCell],
        targetCols: Int,
        cursorCol: Int?,
        into outputRows: inout [[GhosttyTerminalCell]],
        mappedX: inout Int?,
        mappedY: inout Int?
    ) {
        var current: [GhosttyTerminalCell] = []
        current.reserveCapacity(min(cells.count, targetCols))
        var col = 0
        var srcIndex = 0

        while srcIndex < cells.count {
            let cell = cells[srcIndex]
            let w = Int(cell.width)
            if w == 0 {
                srcIndex += 1
                continue
            }
            if col + w > targetCols && col > 0 {
                outputRows.append(current)
                current = []
                col = 0
            }
            if let cursorCol, srcIndex == cursorCol {
                mappedY = outputRows.count
                mappedX = col
            }
            current.append(cell)
            col += w
            if w == 2 && srcIndex + 1 < cells.count && cells[srcIndex + 1].width == 0 {
                current.append(cells[srcIndex + 1])
                srcIndex += 2
            } else {
                srcIndex += 1
            }
        }

        if let cursorCol, mappedY == nil, cursorCol >= cells.count {
            if col >= targetCols {
                outputRows.append(current)
                current = []
                col = 0
            }
            mappedY = outputRows.count
            mappedX = col
        }

        outputRows.append(current)
    }

    private func rowHasVisibleContent(_ row: [GhosttyTerminalCell]) -> Bool {
        row.contains { cell in
            cell.width > 0 && (!isEmptyChar(cell.text) || cell.isInverse)
        }
    }

    private func trimTrailingBlank(
        _ row: [GhosttyTerminalCell],
        preservingThroughCol: Int?,
        defaultBg: GhosttyRGB
    ) -> [GhosttyTerminalCell] {
        var end = row.count
        let minEnd = preservingThroughCol.map { min(row.count, $0 + 1) } ?? 0

        // Pass 1: trim default-background trailing blank cells.
        while end > minEnd {
            let c = row[end - 1]
            if c.width == 0 {
                end -= 1
                continue
            }
            let blankBg = !c.hasExplicitBackground || c.background == defaultBg
            if isEmptyChar(c.text) && blankBg && !c.isInverse {
                end -= 1
            } else {
                break
            }
        }

        // Pass 2: trim long runs (>= 3 cells) of trailing uniform-background blank padding
        // (e.g., Claude Code full-width shaded user-message rows padded with 100+ spaces),
        // while keeping tight 1-2 space inline badge padding (` 终端模式 VT `) intact.
        if end > minEnd {
            var scan = end
            let tailBg = row[end - 1].background
            var blankRun = 0
            while scan > minEnd {
                let c = row[scan - 1]
                if c.width == 0 {
                    scan -= 1
                    continue
                }
                if isEmptyChar(c.text) && c.hasExplicitBackground && c.background == tailBg && !c.isInverse {
                    blankRun += Int(c.width)
                    scan -= 1
                } else {
                    break
                }
            }
            if blankRun >= 3 {
                // If the entire row was shaded whitespace with no visible text, collapse it to empty.
                let hasVisibleBefore = row[0..<scan].contains { $0.width > 0 && (!isEmptyChar($0.text) || $0.isInverse) }
                if !hasVisibleBefore {
                    end = minEnd
                } else {
                    // Leave 1 trailing shaded space for crisp pill padding if present, strip the rest.
                    end = min(end, max(minEnd, scan + 1))
                }
            }
        }

        return end == row.count ? row : Array(row.prefix(end))
    }

    private func fullWidthDividerTemplate(_ cells: [GhosttyTerminalCell]) -> GhosttyTerminalCell? {
        var dashCount = 0
        var template: GhosttyTerminalCell?
        for c in cells where c.width > 0 {
            if isEmptyChar(c.text) { continue }
            guard isHorizontalRule(c.text) else { return nil }
            dashCount += 1
            if template == nil { template = c }
        }
        return dashCount >= 8 ? template : nil
    }

    private func boxBorderTemplate(_ cells: [GhosttyTerminalCell]) -> (left: GhosttyTerminalCell, fill: GhosttyTerminalCell, right: GhosttyTerminalCell)? {
        let nonBlank = cells.filter { $0.width > 0 && !isEmptyChar($0.text) }
        guard nonBlank.count >= 8,
              let first = nonBlank.first,
              let last = nonBlank.last else { return nil }
        let validTop = (first.text == "╭" && last.text == "╮") || (first.text == "┌" && last.text == "┐") || (first.text == "╔" && last.text == "╗")
        let validBottom = (first.text == "╰" && last.text == "╯") || (first.text == "└" && last.text == "┘") || (first.text == "╚" && last.text == "╝")
        guard validTop || validBottom else { return nil }
        let middle = nonBlank.dropFirst().dropLast()
        guard middle.allSatisfy({ isHorizontalRule($0.text) }), let fill = middle.first else { return nil }
        return (first, fill, last)
    }

    private func stripTrailingBoxPipeIfNeeded(
        _ cells: [GhosttyTerminalCell],
        sourceColumns: Int,
        targetColumns: Int,
        cursorCol: Int?,
        defaultBg: GhosttyRGB
    ) -> [GhosttyTerminalCell] {
        guard cells.count >= 4 else { return cells }
        guard let last = cells.last, isVerticalPipe(last.text) else { return cells }
        guard visualWidth(cells) > targetColumns || sourceColumns > targetColumns else { return cells }

        let firstNonBlank = cells.first { $0.width > 0 && !isEmptyChar($0.text) }
        let hasLeadingPipe = firstNonBlank.map { isVerticalPipe($0.text) } ?? false

        // Count whitespace padding immediately preceding the trailing vertical pipe (default or shaded bg).
        var idx = cells.count - 2
        var spacesBeforePipe = 0
        while idx >= 0 {
            let c = cells[idx]
            if c.width == 0 {
                idx -= 1
                continue
            }
            if isEmptyChar(c.text) && !c.isInverse {
                spacesBeforePipe += Int(c.width)
                idx -= 1
            } else {
                break
            }
        }

        // Strip far-right box border / Claude Code right-edge scrollbar when framed or separated by >= 6 blanks.
        guard hasLeadingPipe || spacesBeforePipe >= 6 else { return cells }
        let withoutPipe = Array(cells.dropLast())
        return trimTrailingBlank(withoutPipe, preservingThroughCol: cursorCol, defaultBg: defaultBg)
    }

    /// Detects when a TUI frame (Claude Code / Antigravity) has its hardware cursor parked at the end
    /// of the bottom status bar (typical of cursor-less `rex capture --format=vt` dumps) or hidden while
    /// an active `>` / `❯` composer row sits between two horizontal dividers above the status bar.
    private func resolveComposerCursor(
        in frame: GhosttyTerminalFrame,
        lastUsefulRow: Int
    ) -> (visible: Bool, x: Int?, y: Int?) {
        // Locate a bottom composer region framed by two horizontal dividers (`────` ... `>` / `❯` ... `────`).
        let searchStart = max(0, lastUsefulRow - 12)
        var lowerDividerRow: Int?
        var upperDividerRow: Int?
        for r in stride(from: lastUsefulRow, through: searchStart, by: -1) {
            let trimmed = trimTrailingBlank(frame.grid[r], preservingThroughCol: nil, defaultBg: frame.defaultBackground)
            if fullWidthDividerTemplate(trimmed) != nil {
                if lowerDividerRow == nil {
                    lowerDividerRow = r
                } else {
                    upperDividerRow = r
                    break
                }
            }
        }

        guard let lowerDiv = lowerDividerRow, let upperDiv = upperDividerRow, lowerDiv - upperDiv >= 2 else {
            return (frame.cursorVisible, frame.cursorX, frame.cursorY)
        }

        // Look for an Antigravity `>` or Claude Code `❯` composer prompt row between the two dividers.
        var promptRow: Int?
        var promptLastNonBlankCol: Int?
        var composerHasInverseCursor = false
        for r in (upperDiv + 1)..<lowerDiv {
            let row = frame.grid[r]
            if row.contains(where: { $0.isInverse }) {
                composerHasInverseCursor = true
            }
            let firstNonBlank = row.enumerated().first { $0.element.width > 0 && !isEmptyChar($0.element.text) }
            if promptRow == nil, let first = firstNonBlank, first.element.text == ">" || first.element.text == "❯" {
                promptRow = r
            }
            if promptRow != nil {
                if let lastIdx = row.lastIndex(where: { $0.width > 0 && !isEmptyChar($0.text) }) {
                    promptRow = r
                    let span = Int(row[lastIdx].width)
                    promptLastNonBlankCol = lastIdx + span
                }
            }
        }

        guard let activeComposerRow = promptRow else {
            return (frame.cursorVisible, frame.cursorX, frame.cursorY)
        }

        // Is the current hardware cursor already inside the composer? If so, trust it directly.
        if frame.cursorVisible, let cy = frame.cursorY, cy > upperDiv && cy < lowerDiv {
            return (true, frame.cursorX, cy)
        }

        // If the hardware cursor is sitting below the lower divider (on the status bar!) or hidden:
        let cursorStuckOnStatusBar = frame.cursorVisible && (frame.cursorY ?? -1) >= lowerDiv
        guard cursorStuckOnStatusBar || !frame.cursorVisible else {
            return (frame.cursorVisible, frame.cursorX, frame.cursorY)
        }

        // If Ink/React already drew a real inverse-video cursor inside the composer, hide the bogus status-bar cursor.
        if composerHasInverseCursor {
            return (false, nil, nil)
        }

        // Otherwise place the cursor neatly inside the composer right after the prompt/typed text.
        let promptCells = frame.grid[activeComposerRow]
        let firstNonBlankIdx = promptCells.firstIndex { $0.width > 0 && !isEmptyChar($0.text) } ?? 0
        let lastCol = promptLastNonBlankCol ?? (firstNonBlankIdx + 1)
        let targetCol: Int
        if lastCol <= firstNonBlankIdx + 1 {
            // Empty composer (`> ` or `❯ `): place after prompt + 1 space.
            targetCol = min(max(0, promptCells.count - 1), firstNonBlankIdx + 2)
        } else {
            targetCol = min(max(0, promptCells.count - 1), lastCol)
        }
        return (true, targetCol, activeComposerRow)
    }

    private func splitStatusSegments(
        _ cells: [GhosttyTerminalCell],
        defaultBg: GhosttyRGB
    ) -> (left: [GhosttyTerminalCell], right: [GhosttyTerminalCell], rightStart: Int)? {
        var bestStart = -1
        var bestLen = 0
        var runStart = -1
        var runLen = 0

        for i in 0..<cells.count {
            let c = cells[i]
            let isBlank = c.width > 0 && isEmptyChar(c.text) && (!c.hasExplicitBackground || c.background == defaultBg) && !c.isInverse
            if isBlank {
                if runStart == -1 { runStart = i }
                runLen += Int(c.width)
                if runLen > bestLen {
                    bestLen = runLen
                    bestStart = runStart
                }
            } else if c.width > 0 {
                runStart = -1
                runLen = 0
            }
        }

        // Require a clear layout gap (>= 6 blank columns) separating two non-empty segments.
        guard bestStart > 0, bestLen >= 6, bestStart + bestLen < cells.count else { return nil }
        let rightStart = bestStart + bestLen
        let left = Array(cells[0..<bestStart])
        let right = Array(cells[rightStart...])
        guard rowHasVisibleContent(left), rowHasVisibleContent(right) else { return nil }
        return (left, right, rightStart)
    }

    private func visualWidth(_ cells: [GhosttyTerminalCell]) -> Int {
        cells.reduce(0) { $0 + Int($1.width) }
    }

    /// Truncates a cell run to fit within `maxWidth` columns, appending a styled `…` cell.
    private func ellipsized(_ cells: [GhosttyTerminalCell], maxWidth: Int) -> [GhosttyTerminalCell] {
        guard maxWidth > 0 else { return [] }
        if visualWidth(cells) <= maxWidth { return cells }
        let keepLimit = max(0, maxWidth - 1)
        var result: [GhosttyTerminalCell] = []
        var used = 0
        var lastVisible: GhosttyTerminalCell?
        var i = 0
        while i < cells.count {
            let c = cells[i]
            if c.width == 0 {
                i += 1
                continue
            }
            let w = Int(c.width)
            if used + w > keepLimit { break }
            result.append(c)
            lastVisible = c
            if w == 2, i + 1 < cells.count, cells[i + 1].width == 0 {
                result.append(cells[i + 1])
                i += 2
            } else {
                i += 1
            }
            used += w
        }
        if let template = lastVisible ?? cells.first(where: { $0.width > 0 }) {
            result.append(GhosttyTerminalCell(
                text: "…",
                width: 1,
                foreground: template.foreground,
                background: template.background,
                hasExplicitBackground: template.hasExplicitBackground,
                underlineColor: template.underlineColor,
                isBold: template.isBold,
                isItalic: template.isItalic,
                isFaint: template.isFaint,
                isInverse: template.isInverse,
                isInvisible: template.isInvisible,
                isStrikethrough: template.isStrikethrough,
                isOverline: template.isOverline,
                underlineStyle: template.underlineStyle
            ))
        }
        return result
    }

    private func isEmptyChar(_ text: String) -> Bool {
        text.isEmpty || text == " " || text == "\u{00A0}"
    }

    private func isHorizontalRule(_ text: String) -> Bool {
        guard text.unicodeScalars.count == 1, let v = text.unicodeScalars.first?.value else { return false }
        return (0x2500...0x2501).contains(v) || v == 0x2550 || (0x2574...0x257F).contains(v)
    }

    private func isVerticalPipe(_ text: String) -> Bool {
        text == "│" || text == "┃" || text == "║"
    }

    private func blankCell(_ frame: GhosttyTerminalFrame) -> GhosttyTerminalCell {
        GhosttyTerminalCell(
            text: " ",
            width: 1,
            foreground: frame.defaultForeground,
            background: frame.defaultBackground,
            hasExplicitBackground: false,
            underlineColor: nil,
            isBold: false,
            isItalic: false,
            isFaint: false,
            isInverse: false,
            isInvisible: false,
            isStrikethrough: false,
            isOverline: false,
            underlineStyle: 0
        )
    }
}
