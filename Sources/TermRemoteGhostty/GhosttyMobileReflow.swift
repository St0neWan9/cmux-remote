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

        var outputRows: [[GhosttyTerminalCell]] = []
        outputRows.reserveCapacity(lastUsefulRow + 12)
        var mappedCursorX: Int?
        var mappedCursorY: Int?

        for rowIdx in 0...lastUsefulRow {
            let sourceRow = frame.grid[rowIdx]
            let cursorCol: Int? = (frame.cursorVisible && frame.cursorY == rowIdx) ? frame.cursorX : nil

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

            // 3. Claude Code framed interior lines (`│ ... │`) — strip trailing padded right border so wrapping stays clean.
            let prepared = stripTrailingBoxPipeIfNeeded(trimmed, sourceColumns: frame.columns, targetColumns: targetCols, cursorCol: cursorCol)

            // 4. Split left/right status bar (e.g., `esc to cancel        auto · Gemini 4 Neon · high`).
            if cursorCol == nil, let split = splitStatusSegments(prepared, defaultBg: frame.defaultBackground) {
                let leftWidth = visualWidth(split.left)
                let rightWidth = visualWidth(split.right)
                if leftWidth + rightWidth + 2 <= targetCols {
                    var combined = split.left
                    let gap = targetCols - leftWidth - rightWidth
                    combined.append(contentsOf: repeatElement(blankCell(frame), count: gap))
                    combined.append(contentsOf: split.right)
                    outputRows.append(combined)
                } else {
                    appendWrapped(split.left, targetCols: targetCols, cursorCol: nil, into: &outputRows, mappedX: &mappedCursorX, mappedY: &mappedCursorY)
                    if rightWidth <= targetCols {
                        var rightLine: [GhosttyTerminalCell] = []
                        let lead = targetCols - rightWidth
                        if lead > 0 { rightLine.append(contentsOf: repeatElement(blankCell(frame), count: lead)) }
                        rightLine.append(contentsOf: split.right)
                        outputRows.append(rightLine)
                    } else {
                        appendWrapped(split.right, targetCols: targetCols, cursorCol: nil, into: &outputRows, mappedX: &mappedCursorX, mappedY: &mappedCursorY)
                    }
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
            cursorVisible: frame.cursorVisible && mappedCursorX != nil && mappedCursorY != nil,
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
            cell.width > 0 && (!isEmptyChar(cell.text) || cell.hasExplicitBackground || cell.isInverse)
        }
    }

    private func trimTrailingBlank(
        _ row: [GhosttyTerminalCell],
        preservingThroughCol: Int?,
        defaultBg: GhosttyRGB
    ) -> [GhosttyTerminalCell] {
        var end = row.count
        let minEnd = preservingThroughCol.map { min(row.count, $0 + 1) } ?? 0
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
        cursorCol: Int?
    ) -> [GhosttyTerminalCell] {
        guard cells.count >= 4 else { return cells }
        let firstNonBlank = cells.first { $0.width > 0 && !isEmptyChar($0.text) }
        guard let firstNonBlank, isVerticalPipe(firstNonBlank.text),
              let last = cells.last, isVerticalPipe(last.text) else { return cells }
        // Only strip the closing right border if the box was wider than our mobile viewport.
        guard visualWidth(cells) > targetColumns || sourceColumns > targetColumns else { return cells }
        var trimmed = Array(cells.dropLast())
        let minEnd = cursorCol.map { min(trimmed.count, $0 + 1) } ?? 0
        while trimmed.count > minEnd {
            let c = trimmed[trimmed.count - 1]
            if c.width > 0 && isEmptyChar(c.text) && !c.hasExplicitBackground && !c.isInverse {
                trimmed.removeLast()
            } else {
                break
            }
        }
        return trimmed
    }

    private func splitStatusSegments(
        _ cells: [GhosttyTerminalCell],
        defaultBg: GhosttyRGB
    ) -> (left: [GhosttyTerminalCell], right: [GhosttyTerminalCell])? {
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
        let left = Array(cells[0..<bestStart])
        let right = Array(cells[(bestStart + bestLen)...])
        guard rowHasVisibleContent(left), rowHasVisibleContent(right) else { return nil }
        return (left, right)
    }

    private func visualWidth(_ cells: [GhosttyTerminalCell]) -> Int {
        cells.reduce(0) { $0 + Int($1.width) }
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
