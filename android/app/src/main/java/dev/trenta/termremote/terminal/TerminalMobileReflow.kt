package dev.trenta.termremote.terminal

import kotlin.math.max
import kotlin.math.min

/**
 * Re-layouts wide desktop TUI grids (80–240 columns) to fit a mobile viewport cleanly at a
 * comfortable reading font size, with dedicated handling for Claude Code and Antigravity TUIs:
 * - Resizes horizontal rules (`────`, `════`) to exact mobile width.
 * - Refits Claude Code rounded/box borders (`╭───╮`, `╰───╯`) and strips far-right padded `│`.
 * - Compacts Antigravity / Claude Code split left/right status bars (`? for shortcuts ... model`).
 * - Soft-wraps prose and CJK wide glyphs without splitting double-width characters.
 */
class TerminalMobileReflow {
    fun reflow(frame: TerminalFrame, targetColumns: Int): TerminalFrame {
        val targetCols = max(24, targetColumns)
        if (frame.columns <= targetCols || frame.rows == 0 || frame.columns == 0) {
            return frame
        }

        val blankCell = TerminalCell.blank(frame.defaultFg, frame.defaultBg)

        // Find last non-empty row while always keeping the active cursor row.
        var lastMeaningfulRow = -1
        for (r in 0 until frame.rows) {
            val row = sliceRow(frame, r)
            if (isRowMeaningful(row) || (frame.cursorVisible && frame.cursorY == r)) {
                lastMeaningfulRow = r
            }
        }
        if (lastMeaningfulRow < 0) return frame

        val resolvedCursor = resolveComposerCursor(frame, lastMeaningfulRow)

        val outputRows = ArrayList<List<TerminalCell>>()
        var mappedCursorX = (resolvedCursor.x ?: frame.cursorX).coerceIn(0, targetCols - 1)
        var mappedCursorY = 0
        var cursorMapped = false

        for (r in 0..lastMeaningfulRow) {
            val row = sliceRow(frame, r)
            val cursorCol: Int? = if (resolvedCursor.visible && resolvedCursor.y == r) resolvedCursor.x else null

            // 1. Full-width horizontal divider (Antigravity composer / section rules)
            val divider = fullWidthDividerTemplate(row)
            if (divider != null) {
                if (cursorCol != null) {
                    mappedCursorX = min(cursorCol, targetCols - 1)
                    mappedCursorY = outputRows.size
                    cursorMapped = true
                }
                outputRows.add(List(targetCols) { divider })
                continue
            }

            // 2. Box top/bottom borders (Claude Code `╭───╮` / `╰───╯`)
            val box = boxBorderTemplate(row)
            if (box != null) {
                val fitted = ArrayList<TerminalCell>(targetCols)
                val leadingSpaces = min(box.leadingSpaces, max(0, targetCols - 3))
                repeat(leadingSpaces) { fitted.add(blankCell) }
                fitted.add(box.left)
                val fillCount = max(0, targetCols - leadingSpaces - 2)
                repeat(fillCount) { fitted.add(box.fill) }
                fitted.add(box.right)
                if (cursorCol != null) {
                    mappedCursorX = min(cursorCol, targetCols - 1)
                    mappedCursorY = outputRows.size
                    cursorMapped = true
                }
                outputRows.add(padRow(fitted, targetCols, blankCell))
                continue
            }

            // Trim trailing blanks (including long uniform-bg shaded padding from Claude Code bubbles)
            var content = trimTrailingBlank(row, cursorCol)
            if (content.isEmpty()) {
                if (cursorCol != null) {
                    mappedCursorX = 0
                    mappedCursorY = outputRows.size
                    cursorMapped = true
                }
                outputRows.add(List(targetCols) { blankCell })
                continue
            }

            // Strip Claude Code's far-right padded closing `│` or right-edge scrollbar when wider than mobile
            if (content.size > targetCols || frame.columns > targetCols) {
                content = stripFarRightBoxBorder(content, cursorCol)
                if (content.isEmpty()) {
                    if (cursorCol != null) {
                        mappedCursorX = 0
                        mappedCursorY = outputRows.size
                        cursorMapped = true
                    }
                    outputRows.add(List(targetCols) { blankCell })
                    continue
                }
            }

            // 3. Split left/right status bar (wide internal gap >= 6 blanks): always keep on 1 single line.
            val split = splitStatusBar(content, cursorCol)
            if (split != null) {
                val (left, right, rightOriginStart) = split
                val leftLen = left.size
                val rightLen = right.size
                if (leftLen + 1 + rightLen <= targetCols) {
                    val combined = ArrayList<TerminalCell>(targetCols)
                    combined.addAll(left)
                    val gap = targetCols - leftLen - rightLen
                    repeat(gap) { combined.add(blankCell) }
                    combined.addAll(right)
                    if (cursorCol != null) {
                        mappedCursorY = outputRows.size
                        mappedCursorX = if (cursorCol >= rightOriginStart) {
                            min(targetCols - 1, leftLen + gap + (cursorCol - rightOriginStart))
                        } else {
                            min(targetCols - 1, cursorCol)
                        }
                        cursorMapped = true
                    }
                    outputRows.add(padRow(combined, targetCols, blankCell))
                } else if (rightLen + 4 <= targetCols) {
                    val fittedLeft = ellipsize(left, targetCols - rightLen - 1)
                    val gap = max(1, targetCols - fittedLeft.size - rightLen)
                    val combined = ArrayList<TerminalCell>(targetCols)
                    combined.addAll(fittedLeft)
                    repeat(gap) { combined.add(blankCell) }
                    combined.addAll(right)
                    if (cursorCol != null) {
                        mappedCursorY = outputRows.size
                        mappedCursorX = if (cursorCol >= rightOriginStart) {
                            min(targetCols - 1, fittedLeft.size + gap + (cursorCol - rightOriginStart))
                        } else {
                            min(max(0, fittedLeft.size - 1), cursorCol)
                        }
                        cursorMapped = true
                    }
                    outputRows.add(padRow(combined, targetCols, blankCell))
                } else {
                    val fittedRight = if (rightLen <= targetCols) right else ellipsize(right, targetCols)
                    val padLeft = max(0, targetCols - fittedRight.size)
                    val aligned = ArrayList<TerminalCell>(targetCols)
                    repeat(padLeft) { aligned.add(blankCell) }
                    aligned.addAll(fittedRight)
                    if (cursorCol != null) {
                        mappedCursorY = outputRows.size
                        mappedCursorX = if (cursorCol >= rightOriginStart) {
                            min(targetCols - 1, padLeft + (cursorCol - rightOriginStart))
                        } else {
                            0
                        }
                        cursorMapped = true
                    }
                    outputRows.add(padRow(aligned, targetCols, blankCell))
                }
                continue
            }

            // 4. General soft-wrap preserving colors, badges, and CJK wide characters
            val wrapped = softWrap(content, targetCols, blankCell, cursorCol)
            if (wrapped.cursor != null) {
                mappedCursorX = wrapped.cursor.first
                mappedCursorY = outputRows.size + wrapped.cursor.second
                cursorMapped = true
            }
            outputRows.addAll(wrapped.rows)
        }

        if (outputRows.isEmpty()) {
            outputRows.add(List(targetCols) { blankCell })
        }

        val finalRows = outputRows.size
        val flatCells = ArrayList<TerminalCell>(finalRows * targetCols)
        for (row in outputRows) flatCells.addAll(row)

        return TerminalFrame(
            columns = targetCols,
            rows = finalRows,
            cells = flatCells,
            cursorX = if (cursorMapped) mappedCursorX.coerceIn(0, targetCols - 1) else 0,
            cursorY = if (cursorMapped) mappedCursorY.coerceIn(0, finalRows - 1) else finalRows - 1,
            cursorVisible = resolvedCursor.visible && cursorMapped,
            defaultFg = frame.defaultFg,
            defaultBg = frame.defaultBg,
            cursorColor = frame.cursorColor,
        )
    }

    private fun sliceRow(frame: TerminalFrame, row: Int): List<TerminalCell> {
        val start = row * frame.columns
        val end = min(start + frame.columns, frame.cells.size)
        return if (start < end) frame.cells.subList(start, end) else emptyList()
    }

    private fun isBlank(cell: TerminalCell): Boolean {
        if (cell.width == 0) return false
        val emptyText = cell.text.isEmpty() || cell.text == " "
        val hasBg = !cell.isDefaultBg || cell.isInverse
        return emptyText && !hasBg
    }

    private fun isRowMeaningful(row: List<TerminalCell>): Boolean =
        row.any { it.width > 0 && ((it.text.isNotEmpty() && it.text != " ") || it.isInverse) }

    private fun trimTrailingBlank(row: List<TerminalCell>, cursorCol: Int?): List<TerminalCell> {
        var end = row.size
        val minEnd = cursorCol?.let { min(row.size, it + 1) } ?: 0

        while (end > minEnd) {
            val cell = row[end - 1]
            if (cell.width == 0) {
                end--
                continue
            }
            if (isBlank(cell)) {
                end--
            } else {
                break
            }
        }

        // Trim long runs (>= 3 cells) of uniform-bg shaded whitespace (Claude Code full-row bubbles)
        if (end > minEnd) {
            var scan = end
            val tailBg = row[end - 1].bg
            var blankRun = 0
            while (scan > minEnd) {
                val cell = row[scan - 1]
                if (cell.width == 0) {
                    scan--
                    continue
                }
                val emptyText = cell.text.isEmpty() || cell.text == " "
                if (emptyText && !cell.isDefaultBg && cell.bg == tailBg && !cell.isInverse) {
                    blankRun += cell.width
                    scan--
                } else {
                    break
                }
            }
            if (blankRun >= 3) {
                val hasVisibleBefore = row.subList(0, scan).any {
                    it.width > 0 && ((it.text.isNotEmpty() && it.text != " ") || it.isInverse)
                }
                end = if (!hasVisibleBefore) {
                    minEnd
                } else {
                    min(end, max(minEnd, scan + 1))
                }
            }
        }

        return if (end <= 0) emptyList() else row.subList(0, end)
    }

    private fun fullWidthDividerTemplate(row: List<TerminalCell>): TerminalCell? {
        var template: TerminalCell? = null
        var count = 0
        for (cell in row) {
            if (isBlank(cell)) continue
            if (cell.text in HORIZONTAL_RULE_GLYPHS) {
                if (template == null) template = cell
                count++
            } else {
                return null
            }
        }
        return if (count >= 16) template else null
    }

    private data class BoxBorder(
        val left: TerminalCell,
        val fill: TerminalCell,
        val right: TerminalCell,
        val leadingSpaces: Int,
    )

    private fun boxBorderTemplate(row: List<TerminalCell>): BoxBorder? {
        val firstIdx = row.indexOfFirst { !isBlank(it) }
        val lastIdx = row.indexOfLast { !isBlank(it) }
        if (firstIdx < 0 || lastIdx - firstIdx < 10) return null

        val left = row[firstIdx]
        val right = row[lastIdx]
        val validPair = (left.text == "╭" && right.text == "╮") ||
            (left.text == "╰" && right.text == "╯") ||
            (left.text == "┌" && right.text == "┐") ||
            (left.text == "└" && right.text == "┘") ||
            (left.text == "╔" && right.text == "╗") ||
            (left.text == "╚" && right.text == "╝") ||
            (left.text == "├" && right.text == "┤")
        if (!validPair) return null

        var fill: TerminalCell? = null
        for (i in (firstIdx + 1) until lastIdx) {
            val cell = row[i]
            if (cell.text in HORIZONTAL_RULE_GLYPHS) {
                if (fill == null) fill = cell
            } else {
                return null
            }
        }
        return fill?.let { BoxBorder(left = left, fill = it, right = right, leadingSpaces = firstIdx) }
    }

    private fun stripFarRightBoxBorder(row: List<TerminalCell>, cursorCol: Int?): List<TerminalCell> {
        val last = row.lastOrNull() ?: return row
        if (last.text != "│" && last.text != "┃" && last.text != "║") return row
        val firstNonBlank = row.firstOrNull { it.width > 0 && it.text.isNotEmpty() && it.text != " " }
        val hasLeadingPipe = firstNonBlank?.text in setOf("│", "┃", "║")
        var i = row.size - 2
        var blanksBefore = 0
        while (i >= 0) {
            val cell = row[i]
            if (cell.width == 0) {
                i--
                continue
            }
            val emptyText = cell.text.isEmpty() || cell.text == " "
            if (emptyText && !cell.isInverse) {
                blanksBefore += cell.width
                i--
            } else {
                break
            }
        }
        if (hasLeadingPipe || blanksBefore >= 6) {
            return trimTrailingBlank(row.subList(0, row.size - 1), cursorCol)
        }
        return row
    }

    private data class ResolvedCursor(val visible: Boolean, val x: Int?, val y: Int?)

    private fun resolveComposerCursor(frame: TerminalFrame, lastMeaningfulRow: Int): ResolvedCursor {
        val searchStart = max(0, lastMeaningfulRow - 12)
        var lowerDiv: Int? = null
        var upperDiv: Int? = null
        for (r in lastMeaningfulRow downTo searchStart) {
            val row = sliceRow(frame, r)
            if (fullWidthDividerTemplate(row) != null) {
                if (lowerDiv == null) {
                    lowerDiv = r
                } else {
                    upperDiv = r
                    break
                }
            }
        }
        if (lowerDiv == null || upperDiv == null || lowerDiv - upperDiv < 2) {
            return ResolvedCursor(frame.cursorVisible, frame.cursorX, frame.cursorY)
        }

        var promptRow: Int? = null
        var promptLastCol: Int? = null
        var composerHasInverse = false
        for (r in (upperDiv + 1) until lowerDiv) {
            val row = sliceRow(frame, r)
            if (row.any { it.isInverse }) composerHasInverse = true
            val firstNonBlank = row.withIndex().firstOrNull { it.value.width > 0 && it.value.text.isNotEmpty() && it.value.text != " " }
            if (promptRow == null && firstNonBlank != null && (firstNonBlank.value.text == ">" || firstNonBlank.value.text == "❯")) {
                promptRow = r
            }
            if (promptRow != null) {
                val lastIdx = row.indexOfLast { it.width > 0 && it.text.isNotEmpty() && it.text != " " }
                if (lastIdx >= 0) {
                    promptRow = r
                    promptLastCol = lastIdx + row[lastIdx].width
                }
            }
        }
        val activeRow = promptRow ?: return ResolvedCursor(frame.cursorVisible, frame.cursorX, frame.cursorY)

        if (frame.cursorVisible && frame.cursorY in (upperDiv + 1) until lowerDiv) {
            return ResolvedCursor(true, frame.cursorX, frame.cursorY)
        }

        val stuckOnStatus = frame.cursorVisible && frame.cursorY >= lowerDiv
        if (!stuckOnStatus && frame.cursorVisible) {
            return ResolvedCursor(frame.cursorVisible, frame.cursorX, frame.cursorY)
        }
        if (composerHasInverse) {
            return ResolvedCursor(false, null, null)
        }

        val cells = sliceRow(frame, activeRow)
        val firstIdx = cells.indexOfFirst { it.width > 0 && it.text.isNotEmpty() && it.text != " " }.coerceAtLeast(0)
        val lastCol = promptLastCol ?: (firstIdx + 1)
        val targetCol = if (lastCol <= firstIdx + 1) {
            min(max(0, cells.size - 1), firstIdx + 2)
        } else {
            min(max(0, cells.size - 1), lastCol)
        }
        return ResolvedCursor(true, targetCol, activeRow)
    }

    private data class SplitBar(
        val left: List<TerminalCell>,
        val right: List<TerminalCell>,
        val rightOriginStart: Int,
    )

    private fun splitStatusBar(row: List<TerminalCell>, cursorCol: Int?): SplitBar? {
        var bestStart = -1
        var bestLength = 0
        var runStart = -1

        for (i in row.indices) {
            if (isBlank(row[i])) {
                if (runStart < 0) runStart = i
            } else {
                if (runStart >= 0) {
                    val length = i - runStart
                    if (runStart > 0 && length > bestLength) {
                        bestStart = runStart
                        bestLength = length
                    }
                    runStart = -1
                }
            }
        }

        if (bestStart <= 0 || bestLength < 6) return null
        val rightStart = bestStart + bestLength
        if (rightStart >= row.size) return null

        val left = row.subList(0, bestStart)
        val right = row.subList(rightStart, row.size)
        if (!isRowMeaningful(left) || !isRowMeaningful(right)) return null
        if (cursorCol != null && cursorCol in bestStart until rightStart) return null
        return SplitBar(left = left, right = right, rightOriginStart = rightStart)
    }

    private data class WrapResult(
        val rows: List<List<TerminalCell>>,
        val cursor: Pair<Int, Int>?,
    )

    private fun softWrap(
        content: List<TerminalCell>,
        targetCols: Int,
        blankCell: TerminalCell,
        cursorCol: Int?,
    ): WrapResult {
        val lines = ArrayList<List<TerminalCell>>()
        var current = ArrayList<TerminalCell>(targetCols)
        var mappedCursor: Pair<Int, Int>? = null

        var i = 0
        while (i < content.size) {
            val cell = content[i]
            if (cell.width == 0) {
                i++
                continue
            }
            val span = if (cell.width == 2 && i + 1 < content.size && content[i + 1].width == 0) 2 else 1

            if (current.size + span > targetCols && current.isNotEmpty()) {
                lines.add(padRow(current, targetCols, blankCell))
                current = ArrayList(targetCols)
            }

            if (cursorCol != null && (cursorCol == i || (span == 2 && cursorCol == i + 1))) {
                mappedCursor = current.size to lines.size
            }

            current.add(cell)
            if (span == 2) {
                current.add(content[i + 1])
            }
            i += span
        }

        if (current.isNotEmpty() || lines.isEmpty()) {
            lines.add(padRow(current, targetCols, blankCell))
        }
        return WrapResult(rows = lines, cursor = mappedCursor)
    }

    private fun ellipsize(cells: List<TerminalCell>, maxWidth: Int): List<TerminalCell> {
        if (maxWidth <= 0) return emptyList()
        if (cells.size <= maxWidth) return cells
        val keepLimit = max(0, maxWidth - 1)
        val out = ArrayList<TerminalCell>(maxWidth)
        var i = 0
        var lastVisible: TerminalCell? = null
        while (i < cells.size) {
            val cell = cells[i]
            if (cell.width == 0) {
                i++
                continue
            }
            val span = if (cell.width == 2 && i + 1 < cells.size && cells[i + 1].width == 0) 2 else 1
            if (out.size + span > keepLimit) break
            out.add(cell)
            lastVisible = cell
            if (span == 2) out.add(cells[i + 1])
            i += span
        }
        val template = lastVisible ?: cells.firstOrNull { it.width > 0 }
        if (template != null) {
            out.add(template.copy(text = "…", width = 1))
        }
        return out
    }

    private fun padRow(row: List<TerminalCell>, targetCols: Int, blankCell: TerminalCell): List<TerminalCell> {
        if (row.size == targetCols) return row
        if (row.size > targetCols) return row.subList(0, targetCols)
        val out = ArrayList<TerminalCell>(targetCols)
        out.addAll(row)
        repeat(targetCols - row.size) { out.add(blankCell) }
        return out
    }

    companion object {
        private val HORIZONTAL_RULE_GLYPHS = setOf("─", "━", "═", "┄", "┈", "╌", "⎯", "—")
    }
}
