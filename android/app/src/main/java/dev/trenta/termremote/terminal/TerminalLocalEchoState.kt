package dev.trenta.termremote.terminal

import android.os.SystemClock
import kotlin.math.max
import kotlin.math.min

/**
 * Mosh-style local echo prediction state for Android terminal mirror typing over high-RTT links.
 *
 * Printable characters and Backspaces render locally at 0 ms latency at the terminal cursor, then
 * smoothly trim confirmed prefixes and clear once the authoritative post-send remote frame arrives.
 */
class TerminalLocalEchoState {
    var predictedText: String = ""
        private set
    var pendingBackspaces: Int = 0
        private set

    private var baseRowBeforeCursor: String = ""
    private var lastEditMs: Long = 0L
    private var lastSendFinishedMs: Long = 0L
    private var lastSendSequence: Int = 0
    private var activeGeneration: Int = 0

    val isEmpty: Boolean
        get() = predictedText.isEmpty() && pendingBackspaces == 0

    fun predictInsert(text: String, currentFrame: TerminalFrame?, nowMs: Long = nowElapsedMs()) {
        if (text.isEmpty()) return
        if (text.any { it == '\r' || it == '\n' || it == '\u001b' || it == '\u007f' }) {
            clear()
            return
        }
        if (isEmpty) {
            baseRowBeforeCursor = textBeforeCursor(currentFrame)
        }
        val remaining = max(0, 200 - predictedText.length)
        if (remaining == 0) return
        predictedText += text.take(remaining)
        lastEditMs = nowMs
        activeGeneration += 1
    }

    fun predictBackspace(currentFrame: TerminalFrame?, nowMs: Long = nowElapsedMs()) {
        if (predictedText.isNotEmpty()) {
            predictedText = predictedText.dropLast(1)
            lastEditMs = nowMs
            activeGeneration += 1
            return
        }
        if (isEmpty) {
            baseRowBeforeCursor = textBeforeCursor(currentFrame)
        }
        if (pendingBackspaces < 32) {
            pendingBackspaces += 1
            lastEditMs = nowMs
            activeGeneration += 1
        }
    }

    fun clear() {
        predictedText = ""
        pendingBackspaces = 0
        baseRowBeforeCursor = ""
    }

    fun markInputDispatched(nowMs: Long = nowElapsedMs()) {
        lastSendSequence = activeGeneration
        lastSendFinishedMs = nowMs
    }

    fun reconcile(
        frame: TerminalFrame?,
        frameChanged: Boolean,
        hasPendingInput: Boolean,
        fetchedAfterLastSend: Boolean,
        nowMs: Long = nowElapsedMs(),
    ) {
        if (isEmpty) return

        val idleMs = max(0L, nowMs - lastEditMs)
        if (!hasPendingInput && idleMs > 2_500L) {
            clear()
            return
        }

        val currentBeforeCursor = textBeforeCursor(frame)
        if (predictedText.isNotEmpty() && currentBeforeCursor != baseRowBeforeCursor) {
            val confirmed = confirmedPrefixCount(
                predicted = predictedText,
                previousRemote = baseRowBeforeCursor,
                currentRemote = currentBeforeCursor,
            )
            if (confirmed > 0) {
                predictedText = predictedText.drop(confirmed)
                baseRowBeforeCursor = currentBeforeCursor
                if (isEmpty) return
            }
        }

        if (!hasPendingInput && fetchedAfterLastSend && lastSendSequence == activeGeneration) {
            val sinceSendMs = max(0L, nowMs - lastSendFinishedMs)
            if (frameChanged || currentBeforeCursor != baseRowBeforeCursor || sinceSendMs >= 350L) {
                clear()
            }
        }
    }

    companion object {
        private fun nowElapsedMs(): Long = runCatching { SystemClock.elapsedRealtime() }.getOrElse { System.currentTimeMillis() }

        internal fun confirmedPrefixCount(predicted: String, previousRemote: String, currentRemote: String): Int {
            if (predicted.isEmpty()) return 0
            if (currentRemote.startsWith(previousRemote)) {
                val delta = currentRemote.substring(previousRemote.length)
                if (delta.isNotEmpty() && predicted.startsWith(delta)) {
                    return delta.length
                }
            }
            val maxCheck = min(predicted.length, currentRemote.length)
            for (len in maxCheck downTo 1) {
                val candidate = predicted.substring(0, len)
                if (currentRemote.endsWith(candidate)) {
                    return len
                }
            }
            return 0
        }

        internal fun textBeforeCursor(frame: TerminalFrame?): String {
            if (frame == null || frame.rows <= 0 || frame.columns <= 0) return ""
            val anchor = resolveCursorAnchor(frame) ?: return ""
            val rowOffset = anchor.second * frame.columns
            val limit = min(max(0, anchor.first), frame.columns)
            if (limit <= 0) return ""
            val sb = StringBuilder(limit)
            for (c in 0 until limit) {
                val idx = rowOffset + c
                if (idx >= frame.cells.size) break
                val cell = frame.cells[idx]
                if (cell.width == 0) continue
                sb.append(if (cell.text.isEmpty()) " " else cell.text)
            }
            return sb.toString()
        }

        /** Locates the active text cursor cell (hardware cursor if visible, else Ink inverse-video cursor cell). */
        fun resolveCursorAnchor(frame: TerminalFrame): Pair<Int, Int>? {
            if (frame.rows <= 0 || frame.columns <= 0) return null
            if (frame.cursorVisible && frame.cursorY in 0 until frame.rows && frame.cursorX in 0 until frame.columns) {
                return frame.cursorX to frame.cursorY
            }
            val lowerBound = max(0, frame.rows - 12)
            for (r in (frame.rows - 1) downTo lowerBound) {
                val rowOffset = r * frame.columns
                for (c in 0 until frame.columns) {
                    val idx = rowOffset + c
                    if (idx >= frame.cells.size) break
                    val cell = frame.cells[idx]
                    if (cell.isInverse && cell.width > 0) {
                        return c to r
                    }
                }
            }
            return null
        }
    }
}
