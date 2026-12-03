package dev.trenta.termremote.terminal

import android.os.SystemClock
import android.util.Base64
import java.util.concurrent.atomic.AtomicInteger
import dev.trenta.termremote.protocol.int
import dev.trenta.termremote.protocol.string
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject

/**
 * Coordinates live VT polling, zero-network instant theme switching, and ordered FIFO input
 * delivery for one conversation's terminal mirror.
 */
class TerminalMirrorController(
    private val scope: CoroutineScope,
    initialTheme: TerminalTheme,
) {
    private data class CachedSnapshot(
        val vtBytes: ByteArray?,
        val plainText: String,
        val columns: Int,
        val rows: Int,
        val revision: String,
    )

    private data class QueuedPayload(
        val text: String,
        val coalescible: Boolean,
        val count: Int = 1,
    )

    private val engine = TerminalVtEngine(columns = 80, rows = 24, theme = initialTheme)
    private val localEcho = TerminalLocalEchoState()
    private val pendingInputs = AtomicInteger(0)
    private var lastSnapshot: CachedSnapshot? = null
    private var pollJob: Job? = null
    private var sendJob: Job? = null
    private var inputChannel: Channel<QueuedPayload>? = null
    private var activeFetcher: (suspend (sinceRevision: String?) -> JsonObject)? = null
    @Volatile private var fastFollowTicks = 0
    @Volatile private var lastSendCompletedMs = 0L

    private val _state = MutableStateFlow(TerminalMirrorState(loading = false))
    val state: StateFlow<TerminalMirrorState> = _state.asStateFlow()

    fun start(
        allowsInput: Boolean,
        theme: TerminalTheme,
        fetchScreen: suspend (sinceRevision: String?) -> JsonObject,
        sendInput: suspend (String) -> Unit,
    ) {
        stop()
        engine.setTheme(theme)
        activeFetcher = fetchScreen
        _state.value = TerminalMirrorState(loading = true, allowsInput = allowsInput)

        val channel = Channel<QueuedPayload>(capacity = Channel.UNLIMITED)
        inputChannel = channel

        sendJob = scope.launch {
            for (first in channel) {
                var batch = first
                // Drain and coalesce queued plain-text keystrokes immediately without blocking on pollOnce.
                while (true) {
                    val pendingBatch = mutableListOf(batch)
                    while (true) {
                        val next = channel.tryReceive().getOrNull() ?: break
                        val tail = pendingBatch.last()
                        if (next.coalescible && tail.coalescible && tail.text.length + next.text.length <= 256) {
                            pendingBatch[pendingBatch.lastIndex] = QueuedPayload(
                                text = tail.text + next.text,
                                coalescible = true,
                                count = tail.count + next.count,
                            )
                        } else {
                            pendingBatch.add(next)
                        }
                    }

                    _state.update { it.copy(sending = true) }
                    var failed = false
                    var remainingBatchCount = pendingBatch.sumOf { it.count }
                    for (item in pendingBatch) {
                        try {
                            sendInput(item.text)
                            fastFollowTicks = 4
                            val nowMs = nowElapsedMs()
                            lastSendCompletedMs = nowMs
                            synchronized(localEcho) { localEcho.markInputDispatched(nowMs) }
                        } catch (error: Exception) {
                            failed = true
                            synchronized(localEcho) { localEcho.clear() }
                            _state.update {
                                it.copy(
                                    sending = false,
                                    predictedText = "",
                                    pendingBackspaces = 0,
                                    error = error.message?.takeIf { m -> m.isNotBlank() } ?: "Terminal input failed.",
                                )
                            }
                            break
                        } finally {
                            remainingBatchCount -= item.count
                            pendingInputs.updateAndGet { maxOf(0, it - item.count) }
                        }
                    }
                    if (failed) {
                        if (remainingBatchCount > 0) {
                            pendingInputs.updateAndGet { maxOf(0, it - remainingBatchCount) }
                        }
                        while (true) {
                            val dropped = channel.tryReceive().getOrNull() ?: break
                            pendingInputs.updateAndGet { maxOf(0, it - dropped.count) }
                        }
                        break
                    }

                    val more = channel.tryReceive().getOrNull()
                    if (more != null) {
                        batch = more
                        continue
                    }

                    _state.update { it.copy(sending = false, error = null) }
                    // Pull an immediate follow-up snapshot once the burst finishes so echo feels instant.
                    delay(20L)
                    pollOnce(fetchScreen)
                    break
                }
            }
        }

        pollJob = scope.launch {
            var quietTicks = 0
            while (isActive) {
                val changed = pollOnce(fetchScreen)
                if (changed || fastFollowTicks > 0) {
                    if (fastFollowTicks > 0) fastFollowTicks -= 1
                    quietTicks = 0
                } else {
                    quietTicks = minOf(quietTicks + 1, 5)
                }
                val intervalMs = when {
                    changed || fastFollowTicks > 0 -> 100L
                    quietTicks <= 2 -> 280L
                    else -> 700L
                }
                delay(intervalMs)
            }
        }
    }

    fun stop() {
        pollJob?.cancel()
        pollJob = null
        sendJob?.cancel()
        sendJob = null
        inputChannel?.close()
        inputChannel = null
        activeFetcher = null
        lastSnapshot = null
        pendingInputs.set(0)
        synchronized(localEcho) { localEcho.clear() }
        _state.value = TerminalMirrorState(loading = false)
    }

    fun applyTheme(theme: TerminalTheme) {
        engine.setTheme(theme)
        val cached = lastSnapshot
        if (cached != null) {
            val frame = renderSnapshot(cached)
            _state.update { it.copy(rawFrame = frame) }
        }
    }

    fun refreshNow() {
        val fetcher = activeFetcher ?: return
        scope.launch { pollOnce(fetcher) }
    }

    fun sendVirtualKey(key: TerminalVirtualKey, modifiers: TerminalModifiers) {
        if (!_state.value.allowsInput) return
        val payload = engine.encodeKey(key, modifiers)
        if (payload.isEmpty()) return
        val isPlainPrintable = (modifiers.isEmpty || (modifiers.shift && !modifiers.control && !modifiers.alt && !modifiers.meta)) &&
            payload.length == 1 && payload[0] >= ' ' && payload[0] != '\u007f'
        synchronized(localEcho) {
            when {
                key == TerminalVirtualKey.BACKSPACE && modifiers.isEmpty ->
                    localEcho.predictBackspace(_state.value.rawFrame)
                isPlainPrintable ->
                    localEcho.predictInsert(payload, _state.value.rawFrame)
                else ->
                    localEcho.clear()
            }
        }
        publishLocalEcho()
        enqueue(payload, coalescible = isPlainPrintable)
    }

    fun sendCommittedText(text: String, modifiers: TerminalModifiers) {
        if (!_state.value.allowsInput || text.isEmpty()) return
        val payload = engine.encodeCommittedText(text, modifiers)
        if (payload.isEmpty()) return
        val isPlainPrintable = modifiers.isEmpty &&
            payload.none { it == '\r' || it == '\n' || it == '\u007f' || it == '\u001b' }
        synchronized(localEcho) {
            if (isPlainPrintable) {
                localEcho.predictInsert(payload, _state.value.rawFrame)
            } else {
                localEcho.clear()
            }
        }
        publishLocalEcho()
        enqueue(payload, coalescible = isPlainPrintable)
    }

    fun pasteText(text: String) {
        if (!_state.value.allowsInput || text.isEmpty()) return
        val payload = engine.encodePaste(text)
        if (payload.isNotEmpty()) {
            synchronized(localEcho) { localEcho.clear() }
            publishLocalEcho()
            enqueue(payload, coalescible = false)
        }
    }

    private fun enqueue(payload: String, coalescible: Boolean) {
        if (!_state.value.allowsInput) return
        pendingInputs.incrementAndGet()
        val sent = inputChannel?.trySend(QueuedPayload(payload, coalescible))
        if (sent == null || sent.isFailure) {
            pendingInputs.updateAndGet { maxOf(0, it - 1) }
        }
    }

    private fun publishLocalEcho() {
        val (pred, bs) = synchronized(localEcho) { localEcho.predictedText to localEcho.pendingBackspaces }
        _state.update {
            if (it.predictedText == pred && it.pendingBackspaces == bs) it
            else it.copy(predictedText = pred, pendingBackspaces = bs)
        }
    }

    private fun nowElapsedMs(): Long = runCatching { SystemClock.elapsedRealtime() }.getOrElse { System.currentTimeMillis() }

    private suspend fun pollOnce(fetchScreen: suspend (sinceRevision: String?) -> JsonObject): Boolean {
        val fetchStartedMs = nowElapsedMs()
        return try {
            val previous = lastSnapshot
            val since = if (_state.value.rawFrame != null) previous?.revision?.takeIf { it.isNotEmpty() } else null
            val json = fetchScreen(since)
            val columns = (json.int("columns") ?: 80).coerceAtLeast(1)
            val rows = (json.int("rows") ?: 24).coerceAtLeast(1)
            val revision = json.string("revision").orEmpty()

            // Unchanged fast-path response: Bridge omits VT bytes when revision matches `since`.
            if (previous != null && revision.isNotEmpty() && revision == previous.revision && _state.value.rawFrame != null) {
                val (pred, bs) = synchronized(localEcho) {
                    localEcho.reconcile(
                        frame = _state.value.rawFrame,
                        frameChanged = false,
                        hasPendingInput = pendingInputs.get() > 0,
                        fetchedAfterLastSend = fetchStartedMs >= lastSendCompletedMs,
                    )
                    localEcho.predictedText to localEcho.pendingBackspaces
                }
                if (_state.value.loading || _state.value.error != null ||
                    _state.value.predictedText != pred || _state.value.pendingBackspaces != bs
                ) {
                    _state.update {
                        it.copy(loading = false, error = null, predictedText = pred, pendingBackspaces = bs)
                    }
                }
                return false
            }

            val plainText = json.string("text").orEmpty()
            val vtBase64 = json.string("vt")
            val vtBytes = vtBase64?.takeIf { it.isNotEmpty() }?.let { encoded ->
                runCatching { Base64.decode(encoded, Base64.DEFAULT) }.getOrNull()
            }

            val changed = previous == null ||
                (revision.isNotEmpty() && revision != previous.revision) ||
                columns != previous.columns ||
                rows != previous.rows ||
                plainText != previous.plainText ||
                !(vtBytes contentEquals previous.vtBytes)

            val snap = CachedSnapshot(
                vtBytes = vtBytes,
                plainText = plainText,
                columns = columns,
                rows = rows,
                revision = revision,
            )
            lastSnapshot = snap

            val nextFrame = if (changed || _state.value.rawFrame == null) {
                withContext(Dispatchers.Default) { renderSnapshot(snap) }
            } else {
                _state.value.rawFrame
            }
            val (pred, bs) = synchronized(localEcho) {
                localEcho.reconcile(
                    frame = nextFrame,
                    frameChanged = changed,
                    hasPendingInput = pendingInputs.get() > 0,
                    fetchedAfterLastSend = fetchStartedMs >= lastSendCompletedMs,
                )
                localEcho.predictedText to localEcho.pendingBackspaces
            }
            if (changed || _state.value.rawFrame == null || _state.value.loading || _state.value.error != null ||
                _state.value.predictedText != pred || _state.value.pendingBackspaces != bs
            ) {
                _state.update {
                    it.copy(
                        rawFrame = nextFrame,
                        loading = false,
                        error = null,
                        predictedText = pred,
                        pendingBackspaces = bs,
                    )
                }
            }
            changed
        } catch (error: Exception) {
            _state.update {
                it.copy(
                    loading = false,
                    error = error.message?.takeIf { m -> m.isNotBlank() } ?: "Could not load terminal screen.",
                )
            }
            false
        }
    }

    private fun renderSnapshot(snapshot: CachedSnapshot): TerminalFrame {
        synchronized(engine) {
            engine.reset(columns = snapshot.columns, rows = snapshot.rows)
            val vt = snapshot.vtBytes
            if (vt != null && vt.isNotEmpty()) {
                engine.feed(vt)
            } else {
                engine.feedPlainText(snapshot.plainText)
            }
            return engine.snapshot()
        }
    }
}
