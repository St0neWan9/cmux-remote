package dev.trenta.termremote.data

import dev.trenta.termremote.protocol.array
import dev.trenta.termremote.protocol.asObject
import dev.trenta.termremote.protocol.bool
import dev.trenta.termremote.protocol.double
import dev.trenta.termremote.protocol.int
import dev.trenta.termremote.protocol.string
import kotlinx.serialization.json.JsonElement
import java.time.Instant

/** One quota bucket reported by an agent (5-hour, weekly, per-model, or credits). */
data class AgentQuotaWindow(
    val id: String,
    val label: String,
    val scope: String,
    val model: String? = null,
    val windowMinutes: Int? = null,
    val remainingPercent: Double? = null,
    val usedPercent: Double? = null,
    val remainingAmount: Double? = null,
    val resetsAt: Instant? = null,
    val disabled: Boolean = false,
)

/** Quota state for a single coding agent on the host Mac. */
data class AgentQuotaEntry(
    val agent: String,
    val planTier: String? = null,
    val source: String,
    val updatedAt: Instant? = null,
    val windows: List<AgentQuotaWindow> = emptyList(),
    val statuslineInstalled: Boolean? = null,
    val billing: String? = null,
)

/** Host-wide quota snapshot returned by `GET /v2/quota`. */
data class AgentQuotaSnapshot(
    val agents: List<AgentQuotaEntry> = emptyList(),
    val collectedAt: Instant? = null,
)

internal fun parseQuotaSnapshot(element: JsonElement): AgentQuotaSnapshot? {
    val root = element.asObject() ?: return null
    val agents = root.array("agents").orEmpty().mapNotNull { item ->
        val obj = item.asObject() ?: return@mapNotNull null
        val agent = obj.string("agent") ?: return@mapNotNull null
        val source = obj.string("source") ?: "unavailable"
        val windows = obj.array("windows").orEmpty().mapNotNull { w ->
            val wObj = w.asObject() ?: return@mapNotNull null
            val id = wObj.string("id") ?: return@mapNotNull null
            val label = wObj.string("label") ?: id
            val scope = wObj.string("scope") ?: "other"
            AgentQuotaWindow(
                id = id,
                label = label,
                scope = scope,
                model = wObj.string("model"),
                windowMinutes = wObj.int("windowMinutes"),
                remainingPercent = wObj.double("remainingPercent"),
                usedPercent = wObj.double("usedPercent"),
                remainingAmount = wObj.double("remainingAmount"),
                resetsAt = wObj.string("resetsAt")?.let(::parseIsoInstant),
                disabled = wObj.bool("disabled") ?: false,
            )
        }
        AgentQuotaEntry(
            agent = agent,
            planTier = obj.string("planTier"),
            source = source,
            updatedAt = obj.string("updatedAt")?.let(::parseIsoInstant),
            windows = windows,
            statuslineInstalled = obj.bool("statuslineInstalled"),
            billing = obj.string("billing"),
        )
    }
    return AgentQuotaSnapshot(
        agents = agents,
        collectedAt = root.string("collectedAt")?.let(::parseIsoInstant),
    )
}

private fun parseIsoInstant(text: String): Instant? = runCatching { Instant.parse(text) }.getOrNull()
