package dev.trenta.termremote.terminal

import android.content.Context
import android.text.InputType
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView

/**
 * Hidden Android [View] acting as a direct terminal text editor (`InputConnection`) so typing,
 * Chinese Pinyin composition, voice dictation, Backspace, Return, and hardware keyboard events
 * drive the remote terminal's own input box directly without a separate native text field.
 */
internal class TerminalDirectInputView(context: Context) : View(context) {
    var onCommitText: (String) -> Unit = {}
    var onVirtualKey: (TerminalVirtualKey, TerminalModifiers) -> Unit = { _, _ -> }
    var onComposingTextChanged: (String) -> Unit = {}

    private var activeConnection: DirectTerminalInputConnection? = null
    private var wantsKeyboardFocus = false

    init {
        isFocusable = true
        isFocusableInTouchMode = true
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (wantsKeyboardFocus) {
            requestKeyboardFocus()
        }
    }

    override fun onCheckIsTextEditor(): Boolean = true

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection {
        outAttrs.inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        outAttrs.imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN or EditorInfo.IME_FLAG_NO_EXTRACT_UI or EditorInfo.IME_ACTION_NONE
        val connection = DirectTerminalInputConnection(this)
        activeConnection = connection
        return connection
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (handleKeyEventDown(event)) return true
        return super.onKeyDown(keyCode, event)
    }

    fun clearComposing() {
        activeConnection?.resetBuffer()
        onComposingTextChanged("")
    }

    fun requestKeyboardFocus() {
        wantsKeyboardFocus = true
        post {
            if (!wantsKeyboardFocus || !isAttachedToWindow) return@post
            requestFocus()
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.showSoftInput(this, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    fun releaseKeyboardFocus() {
        wantsKeyboardFocus = false
        clearComposing()
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.hideSoftInputFromWindow(windowToken, 0)
        clearFocus()
    }

    internal fun dispatchCommittedString(raw: String) {
        if (raw.isEmpty()) return
        val normalized = raw.replace("\r\n", "\n").replace("\r", "\n")
        if (!normalized.contains('\n')) {
            onCommitText(normalized)
            return
        }
        val parts = normalized.split('\n')
        for (i in parts.indices) {
            if (parts[i].isNotEmpty()) {
                onCommitText(parts[i])
            }
            if (i < parts.lastIndex) {
                onVirtualKey(TerminalVirtualKey.ENTER, TerminalModifiers())
            }
        }
    }

    internal fun handleKeyEventDown(event: KeyEvent): Boolean {
        @Suppress("DEPRECATION")
        if (event.action == KeyEvent.ACTION_MULTIPLE && !event.characters.isNullOrEmpty()) {
            @Suppress("DEPRECATION")
            dispatchCommittedString(event.characters)
            return true
        }
        if (event.action != KeyEvent.ACTION_DOWN) return false

        val mods = TerminalModifiers(
            shift = event.isShiftPressed,
            control = event.isCtrlPressed,
            alt = event.isAltPressed,
            meta = event.isMetaPressed,
        )

        val mapped = when (event.keyCode) {
            KeyEvent.KEYCODE_DEL -> TerminalVirtualKey.BACKSPACE
            KeyEvent.KEYCODE_FORWARD_DEL -> TerminalVirtualKey.DELETE
            KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> TerminalVirtualKey.ENTER
            KeyEvent.KEYCODE_TAB -> TerminalVirtualKey.TAB
            KeyEvent.KEYCODE_ESCAPE -> TerminalVirtualKey.ESCAPE
            KeyEvent.KEYCODE_DPAD_UP -> TerminalVirtualKey.ARROW_UP
            KeyEvent.KEYCODE_DPAD_DOWN -> TerminalVirtualKey.ARROW_DOWN
            KeyEvent.KEYCODE_DPAD_LEFT -> TerminalVirtualKey.ARROW_LEFT
            KeyEvent.KEYCODE_DPAD_RIGHT -> TerminalVirtualKey.ARROW_RIGHT
            KeyEvent.KEYCODE_MOVE_HOME -> TerminalVirtualKey.HOME
            KeyEvent.KEYCODE_MOVE_END -> TerminalVirtualKey.END
            KeyEvent.KEYCODE_PAGE_UP -> TerminalVirtualKey.PAGE_UP
            KeyEvent.KEYCODE_PAGE_DOWN -> TerminalVirtualKey.PAGE_DOWN
            KeyEvent.KEYCODE_INSERT -> TerminalVirtualKey.INSERT
            else -> null
        }
        if (mapped != null) {
            onVirtualKey(mapped, mods)
            return true
        }

        val unicode = event.getUnicodeChar(event.metaState and (KeyEvent.META_CTRL_MASK or KeyEvent.META_ALT_MASK).inv())
        if (unicode != 0 && (unicode and KeyCharacterMapCombinedBit) == 0) {
            val ch = unicode.toChar()
            if (mods.control || mods.alt) {
                val letterKey = mapAsciiToKey(ch)
                if (letterKey != null) {
                    onVirtualKey(letterKey, mods)
                    return true
                }
            }
            if (ch == '\n' || ch == '\r') {
                onVirtualKey(TerminalVirtualKey.ENTER, TerminalModifiers())
            } else {
                onCommitText(ch.toString())
            }
            return true
        }
        return false
    }

    private fun mapAsciiToKey(ch: Char): TerminalVirtualKey? = when (ch.lowercaseChar()) {
        'a' -> TerminalVirtualKey.A
        'b' -> TerminalVirtualKey.B
        'c' -> TerminalVirtualKey.C
        'd' -> TerminalVirtualKey.D
        'e' -> TerminalVirtualKey.E
        'f' -> TerminalVirtualKey.F
        'g' -> TerminalVirtualKey.G
        'h' -> TerminalVirtualKey.H
        'i' -> TerminalVirtualKey.I
        'j' -> TerminalVirtualKey.J
        'k' -> TerminalVirtualKey.K
        'l' -> TerminalVirtualKey.L
        'm' -> TerminalVirtualKey.M
        'n' -> TerminalVirtualKey.N
        'o' -> TerminalVirtualKey.O
        'p' -> TerminalVirtualKey.P
        'q' -> TerminalVirtualKey.Q
        'r' -> TerminalVirtualKey.R
        's' -> TerminalVirtualKey.S
        't' -> TerminalVirtualKey.T
        'u' -> TerminalVirtualKey.U
        'v' -> TerminalVirtualKey.V
        'w' -> TerminalVirtualKey.W
        'x' -> TerminalVirtualKey.X
        'y' -> TerminalVirtualKey.Y
        'z' -> TerminalVirtualKey.Z
        else -> null
    }

    private inner class DirectTerminalInputConnection(
        private val target: TerminalDirectInputView,
    ) : BaseInputConnection(target, true) {

        fun resetBuffer() {
            editable?.clear()
        }

        override fun setComposingText(text: CharSequence?, newCursorPosition: Int): Boolean {
            val result = super.setComposingText(text, newCursorPosition)
            target.onComposingTextChanged(editable?.toString().orEmpty())
            return result
        }

        override fun setComposingRegion(start: Int, end: Int): Boolean {
            val result = super.setComposingRegion(start, end)
            target.onComposingTextChanged(editable?.toString().orEmpty())
            return result
        }

        override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
            val result = super.commitText(text, newCursorPosition)
            val committed = editable?.toString().orEmpty()
            editable?.clear()
            target.onComposingTextChanged("")
            if (committed.isNotEmpty()) {
                target.dispatchCommittedString(committed)
            }
            return result
        }

        override fun finishComposingText(): Boolean {
            val result = super.finishComposingText()
            val remaining = editable?.toString().orEmpty()
            editable?.clear()
            target.onComposingTextChanged("")
            if (remaining.isNotEmpty()) {
                target.dispatchCommittedString(remaining)
            }
            return result
        }

        override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
            val bufLen = editable?.length ?: 0
            if (bufLen == 0) {
                repeat(beforeLength.coerceIn(0, 32)) {
                    target.onVirtualKey(TerminalVirtualKey.BACKSPACE, TerminalModifiers())
                }
                repeat(afterLength.coerceIn(0, 32)) {
                    target.onVirtualKey(TerminalVirtualKey.DELETE, TerminalModifiers())
                }
                return true
            }
            val overflowBefore = (beforeLength - bufLen).coerceIn(0, 32)
            val result = super.deleteSurroundingText(beforeLength, afterLength)
            target.onComposingTextChanged(editable?.toString().orEmpty())
            repeat(overflowBefore) {
                target.onVirtualKey(TerminalVirtualKey.BACKSPACE, TerminalModifiers())
            }
            return result
        }

        override fun deleteSurroundingTextInCodePoints(beforeLength: Int, afterLength: Int): Boolean {
            return deleteSurroundingText(beforeLength, afterLength)
        }

        override fun sendKeyEvent(event: KeyEvent): Boolean {
            if (event.action == KeyEvent.ACTION_DOWN) {
                val bufLen = editable?.length ?: 0
                if (event.keyCode == KeyEvent.KEYCODE_DEL && bufLen > 0) {
                    val result = super.sendKeyEvent(event)
                    target.onComposingTextChanged(editable?.toString().orEmpty())
                    return result
                }
                if ((event.keyCode == KeyEvent.KEYCODE_ENTER || event.keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER) && bufLen > 0) {
                    finishComposingText()
                }
                if (target.handleKeyEventDown(event)) return true
            } else {
                @Suppress("DEPRECATION")
                val isMultiple = event.action == KeyEvent.ACTION_MULTIPLE
                if (isMultiple && target.handleKeyEventDown(event)) return true
            }
            return super.sendKeyEvent(event)
        }
    }

    companion object {
        private const val KeyCharacterMapCombinedBit = 0x80000000.toInt()
    }
}

/**
 * Mounts an invisible [TerminalDirectInputView] so the Android system IME types directly into
 * the remote terminal's input box while exposing inline composing text for cursor pre-edit rendering.
 */
@Composable
fun TerminalDirectInputBridge(
    active: Boolean,
    focusTrigger: Int,
    onCommitText: (String) -> Unit,
    onVirtualKey: (TerminalVirtualKey, TerminalModifiers) -> Unit,
    onComposingTextChanged: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val latestCommit by rememberUpdatedState(onCommitText)
    val latestKey by rememberUpdatedState(onVirtualKey)
    val latestComposing by rememberUpdatedState(onComposingTextChanged)
    val viewHolder = remember { arrayOfNulls<TerminalDirectInputView>(1) }

    AndroidView(
        factory = { ctx ->
            TerminalDirectInputView(ctx).apply {
                this.onCommitText = { latestCommit(it) }
                this.onVirtualKey = { key, mods -> latestKey(key, mods) }
                this.onComposingTextChanged = { latestComposing(it) }
                viewHolder[0] = this
            }
        },
        update = { view ->
            view.onCommitText = { latestCommit(it) }
            view.onVirtualKey = { key, mods -> latestKey(key, mods) }
            view.onComposingTextChanged = { latestComposing(it) }
            viewHolder[0] = view
        },
        modifier = modifier
            .size(1.dp)
            .alpha(0f)
            .testTag("mirror.ime.responder"),
    )

    LaunchedEffect(active, focusTrigger) {
        val view = viewHolder[0] ?: return@LaunchedEffect
        if (active) {
            view.requestKeyboardFocus()
        } else {
            view.releaseKeyboardFocus()
        }
    }

    DisposableEffect(Unit) {
        onDispose {
            viewHolder[0]?.releaseKeyboardFocus()
            viewHolder[0] = null
        }
    }
}
