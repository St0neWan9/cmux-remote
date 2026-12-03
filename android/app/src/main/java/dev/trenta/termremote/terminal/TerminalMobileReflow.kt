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

        val outputRows = ArrayList<List<TerminalCell>>()
        var mappedCursorX = frame.cursorX.coerceIn(0, targetCols - 1)
        var mappedCursorY = 0
        var cursorMapped = false

        for (r in 0..lastMeaningfulRow) {
            val row = sliceRow(frame, r)
            val cursorCol: Int? = if (frame.cursorVisible && frame.cursorY == r) frame.cursorX else null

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

            // Trim trailing blanks while preserving cursor position
            val trimmedEnd = lastNonBlankIndex(row, cursorCol)
            if (trimmedEnd < 0) {
                if (cursorCol != null) {
                    mappedCursorX = 0
                    mappedCursorY = outputRows.size
                    cursorMapped = true
                }
                outputRows.add(List(targetCols) { blankCell })
                continue
            }

            var content = row.subList(0, trimmedEnd + 1)
            // Strip Claude Code's far-right padded closing `│` when the row exceeds mobile width
            if (content.size > targetCols) {
                content = stripFarRightBoxBorder(content)
            }

            // 3. Split left/right status bar (wide internal gap >= 6 blanks)
            val split = splitStatusBar(content, cursorCol)
            if (split != null) {
                val (left, right, rightOriginStart) = split
                val leftLen = left.size
                val rightLen = right.size
                if (leftLen + 2 + rightLen <= targetCols) {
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
                } else {
                    val leftWrap = softWrap(left, targetCols, blankCell, cursorCol?.takeIf { it < rightOriginStart })
                    if (leftWrap.cursor != null) {
                        mappedCursorX = leftWrap.cursor.first
                        mappedCursorY = outputRows.size + leftWrap.cursor.second
                        cursorMapped = true
                    }
                    outputRows.addAll(leftWrap.rows)

                    val rightCursor = cursorCol?.takeIf { it >= rightOriginStart }?.let { it - rightOriginStart }
                    if (rightLen <= targetCols) {
                        val padLeft = targetCols - rightLen
                        val aligned = ArrayList<TerminalCell>(targetCols)
                        repeat(padLeft) { aligned.add(blankCell) }
                        aligned.addAll(right)
                        if (rightCursor != null) {
                            mappedCursorX = min(targetCols - 1, padLeft + rightCursor)
                            mappedCursorY = outputRows.size
                            cursorMapped = true
                        }
                        outputRows.add(padRow(aligned, targetCols, blankCell))
                    } else {
                        val rightWrap = softWrap(right, targetCols, blankCell, rightCursor)
                        if (rightWrap.cursor != null) {
                            mappedCursorX = rightWrap.cursor.first
                            mappedCursorY = outputRows.size + rightWrap.cursor.second
                            cursorMapped = true
                        }
                        outputRows.addAll(rightWrap.rows)
                    }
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
            cursorVisible = frame.cursorVisible,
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
        row.any { !isBlank(it) && it.width > 0 }

    private fun lastNonBlankIndex(row: List<TerminalCell>, cursorCol: Int?): Int {
        var last = -1
        for (i in row.indices.reversed()) {
            val cell = row[i]
            if (!isBlank(cell) || cell.width == 0) {
                last = i
                break
            }
        }
        if (cursorCol != null) {
            last = max(last, min(cursorCol, row.lastIndex))
        }
        return last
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

    private fun stripFarRightBoxBorder(row: List<TerminalCell>): List<TerminalCell> {
        val last = row.lastOrNull() ?: return row
        if (last.text != "│" && last.text != "┃" && last.text != "║") return row
        var i = row.size - 2
        var blanksBefore = 0
        while (i >= 0 && isBlank(row[i])) {
            blanksBefore++
            i--
        }
        if (blanksBefore >= 6 && i >= 0) {
            return row.subList(0, i + 1)
        }
        return row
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
