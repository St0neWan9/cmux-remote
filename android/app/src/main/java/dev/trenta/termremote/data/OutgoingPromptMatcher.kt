package dev.trenta.termremote.data

/**
 * Mirrors the iPhone's `OutgoingPromptMatcher`: a prompt sent from the phone is
 * drawn at the tail of the conversation until the Mac records it.
 */
object OutgoingPromptMatcher {
    /**
     * Whether [messages] now carries the prompt sent as [text] after [afterSeq].
     *
     * Text is compared with whitespace collapsed, because the Mac records the
     * prompt rather than the draft. A re-written prompt (image placeholders, a
     * paste summary) is still this phone's prompt when a new user message
     * appears in the same history; a changed history is only trusted on text,
     * since its old messages all look new.
     */
    fun recorded(
        text: String,
        afterSeq: Int?,
        generation: String?,
        knownUserIDs: Set<String>,
        historyGeneration: String,
        messages: List<ChatMessage>,
        queuedPrompts: List<QueuedPromptInfo> = emptyList(),
        confirmedSent: Boolean = false,
        currentTurnCompleted: Boolean = false,
    ): Boolean {
        val wanted = normalized(text)
        if (wanted.isNotEmpty() && queuedPrompts.any { item ->
                val queued = normalized(item.text)
                queued.isNotEmpty() && (queued == wanted || queued.startsWith(wanted) || wanted.startsWith(queued))
            }
        ) {
            return true
        }
        val users = messages.filter { it.kind == "prose" && it.role == "user" }
        fun recordedAfter(message: ChatMessage): Boolean {
            // A message that already existed at send time is not the prompt.
            if (message.id in knownUserIDs) return false
            if (generation != historyGeneration || afterSeq == null) return true
            return message.seq > afterSeq
        }
        if (wanted.isNotEmpty() && users.any { recordedAfter(it) && normalized(it.text).contains(wanted) }) {
            return true
        }
        if (generation == historyGeneration && users.any { recordedAfter(it) }) {
            return true
        }
        // If a confirmed send scrolled completely past the newest archive page (e.g. a mid-turn prompt
        // absorbed while the phone was away, followed by long tool loops, compaction, or turn completion),
        // the prompt's user record is no longer on this page and must not remain pinned at the bottom forever.
        val firstSeq = messages.firstOrNull()?.seq
        if (confirmedSent && generation == historyGeneration && afterSeq != null && firstSeq != null && firstSeq > afterSeq) {
            val hasCompaction = messages.any { it.kind == "status" && it.status == "context_compacted" }
            val agentSteps = messages.count { it.role == "agent" || it.role == "assistant" }
            if (currentTurnCompleted || hasCompaction || agentSteps >= 3) {
                return true
            }
        }
        return false
    }

    fun normalized(text: String): String =
        text.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ")
}
