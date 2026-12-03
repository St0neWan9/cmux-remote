package dev.trenta.termremote.terminal

import android.graphics.Paint
import android.graphics.Typeface
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/**
 * Renders a [TerminalFrame] using native Android text/canvas drawing for crisp monospace
 * alignment, CJK double-width glyphs, WCAG contrast adaptation across light/dark themes,
 * and either mobile reflow (vertical auto-follow) or desktop grid (2D scroll + fit/1:1).
 */
@Composable
fun TerminalMirrorCanvas(
    frame: TerminalFrame?,
    fallbackBackground: TerminalRgb,
    fontSizeSp: Int,
    reflowMode: Boolean,
    fitToWidth: Boolean,
    composingText: String = "",
    predictedText: String = "",
    pendingBackspaces: Int = 0,
    scrollToBottomTrigger: Int = 0,
    onViewportColumnsChanged: (Int) -> Unit,
    onTap: () -> Unit,
    onDoubleTap: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val density = LocalDensity.current
    val baseFontPx = with(density) { fontSizeSp.sp.toPx() }
    val horizontalPadDp = 8.dp
    val horizontalPadPx = with(density) { horizontalPadDp.toPx() }

    val baseMetrics = remember(baseFontPx) { measureMonospace(baseFontPx) }

    BoxWithConstraints(
        modifier = modifier
            .fillMaxSize()
            .background(fallbackBackground.toColor())
            .pointerInput(reflowMode, onTap, onDoubleTap) {
                detectTapGestures(
                    onTap = { onTap() },
                    onDoubleTap = { if (!reflowMode) onDoubleTap() },
                )
            },
    ) {
        val viewportWidthPx = with(density) { maxWidth.toPx() }
        val usableWidthPx = max(1f, viewportWidthPx - horizontalPadPx * 2f)
        val fittingColumns = max(24, floor(usableWidthPx / baseMetrics.cellWidth).toInt())

        LaunchedEffect(fittingColumns) {
            onViewportColumnsChanged(fittingColumns)
        }

        if (frame == null) return@BoxWithConstraints

        val effectiveScale = if (reflowMode) {
            1f
        } else if (fitToWidth) {
            val rawWidth = max(1f, frame.columns * baseMetrics.cellWidth)
            min(1f, max(0.32f, usableWidthPx / rawWidth))
        } else {
            1f
        }

        val drawFontPx = baseFontPx * effectiveScale
        val metrics = remember(drawFontPx) { measureMonospace(drawFontPx) }
        val paints = remember(drawFontPx) { TerminalPaints(drawFontPx) }

        val gridWidthPx = max(usableWidthPx, frame.columns * metrics.cellWidth + horizontalPadPx * 2f)
        val gridHeightPx = max(1f, frame.rows * metrics.cellHeight)
        val gridWidthDp = with(density) { gridWidthPx.toDp() }
        val gridHeightDp = with(density) { gridHeightPx.toDp() }

        val verticalScroll = rememberScrollState()
        val horizontalScroll = rememberScrollState()
        var hasInitialScroll by remember(reflowMode) { mutableStateOf(false) }
        var pinnedToBottom by remember(reflowMode) { mutableStateOf(true) }

        // Track user scroll position: pulling up detaches auto-follow; returning near bottom re-attaches.
        LaunchedEffect(verticalScroll.value, verticalScroll.maxValue, verticalScroll.isScrollInProgress) {
            if (reflowMode && hasInitialScroll && verticalScroll.maxValue > 0) {
                val distFromBottom = verticalScroll.maxValue - verticalScroll.value
                val threshold = (metrics.cellHeight * 1.5f).toInt().coerceAtLeast(24)
                pinnedToBottom = distFromBottom <= threshold
            }
        }

        // Auto-follow bottom only on initial open or while the user stays pinned to the bottom.
        LaunchedEffect(frame.rows, verticalScroll.maxValue, reflowMode) {
            if (reflowMode && verticalScroll.maxValue > 0 && !verticalScroll.isScrollInProgress) {
                if (!hasInitialScroll || pinnedToBottom) {
                    hasInitialScroll = true
                    verticalScroll.scrollTo(verticalScroll.maxValue)
                }
            }
        }

        // Re-pin and scroll cleanly to the terminal's input box whenever the user opens the keyboard or types.
        LaunchedEffect(scrollToBottomTrigger) {
            if (scrollToBottomTrigger > 0 && reflowMode) {
                pinnedToBottom = true
                hasInitialScroll = true
                if (verticalScroll.maxValue > 0) {
                    verticalScroll.animateScrollTo(verticalScroll.maxValue)
                }
            }
        }

        val scrollModifier = if (reflowMode) {
            Modifier
                .fillMaxSize()
                .verticalScroll(verticalScroll)
        } else {
            Modifier
                .fillMaxSize()
                .verticalScroll(verticalScroll)
                .horizontalScroll(horizontalScroll)
        }

        Box(
            modifier = scrollModifier.padding(top = 26.dp, bottom = 12.dp),
        ) {
            Canvas(
                modifier = Modifier
                    .width(gridWidthDp)
                    .height(gridHeightDp),
            ) {
                val defaultBg = frame.defaultBg
                drawRect(color = defaultBg.toColor(), size = size)

                val cols = frame.columns
                val rows = frame.rows
                val cellW = metrics.cellWidth
                val cellH = metrics.cellHeight
                val baseline = metrics.baselineOffset
                val padX = horizontalPadPx

                // Pass 1: non-default cell backgrounds + cursor fill
                for (r in 0 until rows) {
                    val rowTop = r * cellH
                    val rowOffset = r * cols
                    for (c in 0 until cols) {
                        val idx = rowOffset + c
                        if (idx >= frame.cells.size) break
                        val cell = frame.cells[idx]
                        if (!cell.isDefaultBg || cell.isInverse) {
                            val drawBg = if (cell.isInverse) {
                                cell.bg
                            } else {
                                cell.bg.adaptedBackground(defaultBg)
                            }
                            drawRect(
                                color = drawBg.toColor(),
                                topLeft = Offset(padX + c * cellW, rowTop),
                                size = Size(cellW + 0.5f, cellH + 0.5f),
                            )
                        }
                    }
                }

                val hasLocalEcho = predictedText.isNotEmpty() || pendingBackspaces > 0
                val localEchoAnchor = if (hasLocalEcho) TerminalLocalEchoState.resolveCursorAnchor(frame) else null

                if (localEchoAnchor == null && frame.cursorVisible && frame.cursorX in 0 until cols && frame.cursorY in 0 until rows) {
                    drawRect(
                        color = frame.cursorColor.toColor(0.55f),
                        topLeft = Offset(padX + frame.cursorX * cellW, frame.cursorY * cellH),
                        size = Size(cellW, cellH),
                    )
                }

                // Pass 2: glyphs + underline / strikethrough
                drawIntoCanvas { canvas ->
                    val native = canvas.nativeCanvas
                    for (r in 0 until rows) {
                        val rowTop = r * cellH
                        val textY = rowTop + baseline
                        val rowOffset = r * cols
                        for (c in 0 until cols) {
                            val idx = rowOffset + c
                            if (idx >= frame.cells.size) break
                            val cell = frame.cells[idx]
                            if (cell.width == 0 || cell.isInvisible) continue

                            val x = padX + c * cellW
                            val spanW = cellW * max(1, cell.width)

                            val effectiveBg = when {
                                cell.isInverse -> cell.bg
                                !cell.isDefaultBg -> cell.bg.adaptedBackground(defaultBg)
                                else -> defaultBg
                            }
                            val minRatio = when {
                                isBoxDrawingGlyph(cell.text) -> 1.8
                                cell.isFaint -> 2.6
                                else -> 4.2
                            }
                            val adaptedFg = if (cell.isDefaultFg && !cell.isInverse) {
                                cell.fg
                            } else {
                                cell.fg.adjustedForContrast(effectiveBg, minimumRatio = minRatio)
                            }
                            val alpha = if (cell.isFaint) 170 else 255

                            if (cell.text.isNotEmpty() && cell.text != " ") {
                                val paint = paints.select(bold = cell.isBold, italic = cell.isItalic)
                                paint.color = adaptedFg.toArgb(alpha)
                                native.drawText(cell.text, x, textY, paint)
                            }

                            if (cell.isUnderline) {
                                val uColor = adaptedFg.toColor(alpha / 255f)
                                drawRect(
                                    color = uColor,
                                    topLeft = Offset(x, rowTop + cellH - max(1.5f, cellH * 0.08f)),
                                    size = Size(spanW, max(1f, cellH * 0.06f)),
                                )
                            }
                            if (cell.isStrikethrough) {
                                val sColor = adaptedFg.toColor(alpha / 255f)
                                drawRect(
                                    color = sColor,
                                    topLeft = Offset(x, rowTop + cellH * 0.52f),
                                    size = Size(spanW, max(1f, cellH * 0.06f)),
                                )
                            }
                        }
                    }

                    // Pass 3: Mosh-style instant local echo prediction (0ms feedback before remote confirmation).
                    var preeditOriginX: Float? = null
                    var preeditOriginRow: Int? = null
                    if (localEchoAnchor != null) {
                        val promptFloor = if (localEchoAnchor.first >= 2) 2 else 0
                        val effectiveCol = max(promptFloor, localEchoAnchor.first - pendingBackspaces)
                        val startX = padX + effectiveCol * cellW
                        val rowY = localEchoAnchor.second * cellH
                        val maxRightX = max(startX + cellW, size.width - padX)

                        // Clear erased cells, old inverse cursor, and any faint placeholder text to the right.
                        drawRect(
                            color = defaultBg.toColor(),
                            topLeft = Offset(startX, rowY),
                            size = Size(max(cellW, maxRightX - startX), cellH),
                        )

                        var cursorX = startX
                        if (predictedText.isNotEmpty()) {
                            val paint = paints.select(bold = false, italic = false)
                            val fgColor = frame.defaultFg.adjustedForContrast(defaultBg, minimumRatio = 4.5)
                            paint.color = fgColor.toArgb(255)
                            val availW = max(cellW, maxRightX - startX - cellW)
                            var visible = predictedText
                            while (paint.measureText(visible) > availW && visible.length > 1) {
                                visible = visible.substring(1)
                            }
                            native.drawText(visible, startX, rowY + baseline, paint)
                            cursorX = min(maxRightX - cellW, startX + paint.measureText(visible))
                        }

                        drawRect(
                            color = frame.cursorColor.toColor(0.65f),
                            topLeft = Offset(cursorX, rowY),
                            size = Size(cellW, cellH),
                        )
                        preeditOriginX = cursorX
                        preeditOriginRow = localEchoAnchor.second
                    }

                    // Pass 4: Draw inline IME pre-edit text directly at the active cursor (after any predicted text).
                    if (composingText.isNotEmpty()) {
                        val anchorX: Float
                        val anchorRow: Int
                        if (preeditOriginX != null && preeditOriginRow != null) {
                            anchorX = preeditOriginX
                            anchorRow = preeditOriginRow
                        } else {
                            val fallback = resolvePreeditAnchor(frame)
                            if (fallback != null) {
                                anchorX = padX + fallback.first * cellW
                                anchorRow = fallback.second
                            } else {
                                anchorX = -1f
                                anchorRow = -1
                            }
                        }
                        if (anchorRow >= 0) {
                            val paint = paints.select(bold = false, italic = false)
                            val fgColor = frame.defaultFg.adjustedForContrast(defaultBg, minimumRatio = 4.5)
                            paint.color = fgColor.toArgb(255)
                            val textWidth = paint.measureText(composingText)
                            val innerPad = max(4f, cellW * 0.35f)
                            val boxW = max(cellW, textWidth + innerPad * 2f)
                            val maxX = max(padX, size.width - padX - boxW)
                            val boxX = min(maxX, anchorX)
                            val boxY = anchorRow * cellH
                            val isDarkBg = defaultBg.relativeLuminance < 0.35
                            val pillBg = if (isDarkBg) Color(0xF03A5A99) else Color(0xF5DBEAFE)
                            val underlineBg = if (isDarkBg) Color(0xFF8BB4FF) else Color(0xFF2563EB)

                            drawRoundRect(
                                color = pillBg,
                                topLeft = Offset(boxX, boxY),
                                size = Size(boxW, cellH),
                                cornerRadius = CornerRadius(4f, 4f),
                            )
                            native.drawText(composingText, boxX + innerPad, boxY + baseline, paint)
                            drawRect(
                                color = underlineBg,
                                topLeft = Offset(boxX + 2f, boxY + cellH - max(2f, cellH * 0.09f)),
                                size = Size(max(2f, boxW - 4f), max(1.8f, cellH * 0.08f)),
                            )
                        }
                    }
                }
            }
        }
    }
}

private fun resolvePreeditAnchor(frame: TerminalFrame): Pair<Int, Int>? {
    TerminalLocalEchoState.resolveCursorAnchor(frame)?.let { return it }
    if (frame.rows <= 0 || frame.columns <= 0) return null
    return 0 to (frame.rows - 1)
}

private data class MonospaceMetrics(
    val cellWidth: Float,
    val cellHeight: Float,
    val baselineOffset: Float,
)

private fun measureMonospace(fontPx: Float): MonospaceMetrics {
    val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        typeface = Typeface.MONOSPACE
        textSize = fontPx
    }
    val cellWidth = max(4f, paint.measureText("M"))
    val fm = paint.fontMetrics
    val ascent = -fm.ascent
    val descent = fm.descent
    val lineHeight = ceil((ascent + descent + max(2f, fontPx * 0.18f)).toDouble()).toFloat()
    val baselineOffset = ascent + max(1f, (lineHeight - (ascent + descent)) * 0.45f)
    return MonospaceMetrics(
        cellWidth = cellWidth,
        cellHeight = max(8f, lineHeight),
        baselineOffset = baselineOffset,
    )
}

private class TerminalPaints(fontPx: Float) {
    private val regular = makePaint(fontPx, Typeface.NORMAL)
    private val bold = makePaint(fontPx, Typeface.BOLD)
    private val italic = makePaint(fontPx, Typeface.ITALIC)
    private val boldItalic = makePaint(fontPx, Typeface.BOLD_ITALIC)

    fun select(bold: Boolean, italic: Boolean): Paint = when {
        bold && italic -> boldItalic
        bold -> this.bold
        italic -> this.italic
        else -> regular
    }

    companion object {
        private fun makePaint(fontPx: Float, style: Int): Paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = Typeface.create(Typeface.MONOSPACE, style)
            textSize = fontPx
            isSubpixelText = true
        }
    }
}

private fun isBoxDrawingGlyph(text: String): Boolean {
    if (text.length != 1) return false
    val code = text[0].code
    return code in 0x2500..0x257F
}
