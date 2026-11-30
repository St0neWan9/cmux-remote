package dev.trenta.termremote.ui

import android.text.format.DateUtils
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Computer
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import dev.trenta.termremote.R
import dev.trenta.termremote.data.AgentQuotaEntry
import dev.trenta.termremote.data.AgentQuotaSnapshot
import dev.trenta.termremote.data.AgentQuotaWindow
import dev.trenta.termremote.ui.components.FloatingSurface
import dev.trenta.termremote.ui.theme.MobileDesign
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.math.roundToInt

private val QuotaDanger = Color(0xFFD93838)

private fun quotaStatusColor(remainingPercent: Double?): Color = when {
    remainingPercent == null -> MobileDesign.Muted
    remainingPercent > 50.0 -> MobileDesign.Good
    remainingPercent >= 20.0 -> MobileDesign.Warning
    else -> QuotaDanger
}

private fun shortAgentName(agent: String): String = when (agent) {
    "claude" -> "Claude"
    "antigravity" -> "Antigravity"
    "codex" -> "Codex"
    else -> agent.replaceFirstChar { it.uppercase() }
}

private fun displayAgentName(agent: String): String = when (agent) {
    "claude" -> "Claude Code"
    "antigravity" -> "Antigravity"
    "codex" -> "Codex"
    else -> agent.replaceFirstChar { it.uppercase() }
}

/** Compact horizontal row of remaining-quota pills shown above the session list. */
@Composable
fun QuotaSummaryStrip(
    snapshots: List<Triple<String, String, AgentQuotaSnapshot>>,
    multipleHosts: Boolean,
    onOpenDetail: () -> Unit,
) {
    val creditsTag = stringResource(R.string.quota_window_credits)
    val thirdPartyTag = stringResource(R.string.quota_pool_third_party)
    val chips = snapshots.flatMap { (hostID, hostName, snapshot) ->
        snapshot.agents.filter { it.windows.isNotEmpty() }.mapNotNull { entry ->
            val parts = entry.windows.take(2).mapNotNull { window ->
                val duration = when (window.scope) {
                    "five_hour" -> "5h"
                    "weekly" -> "7d"
                    "credits" -> creditsTag
                    else -> window.model ?: window.label
                }
                val tag = if (window.scope != "credits" && !window.model.isNullOrBlank()) {
                    val pool = if (window.model.equals("3p", ignoreCase = true) || window.model.equals("third-party", ignoreCase = true)) {
                        thirdPartyTag
                    } else {
                        window.model
                    }
                    "$pool $duration"
                } else {
                    duration
                }
                when {
                    window.remainingPercent != null -> "$tag ${window.remainingPercent.roundToInt()}%"
                    window.remainingAmount != null -> "$tag ${window.remainingAmount.roundToInt()}"
                    else -> null
                }
            }
            if (parts.isEmpty()) return@mapNotNull null
            val lowest = entry.windows.mapNotNull { it.remainingPercent }.minOrNull()
            val label = if (multipleHosts) "$hostName · ${shortAgentName(entry.agent)}" else shortAgentName(entry.agent)
            Triple("$hostID:${entry.agent}", label to parts.joinToString(" · "), lowest)
        }
    }
    if (chips.isEmpty()) return

    val bleed = MobileDesign.PageInset
    val rise = 8.dp
    Row(
        modifier = Modifier
            .layout { measurable, constraints ->
                val x = bleed.roundToPx()
                val y = rise.roundToPx()
                val wide = if (constraints.hasBoundedWidth) constraints.maxWidth + 2 * x else constraints.maxWidth
                val placeable = measurable.measure(constraints.copy(minWidth = wide, maxWidth = wide))
                val width = if (constraints.hasBoundedWidth) constraints.maxWidth else placeable.width - 2 * x
                layout(width, placeable.height - 2 * y) { placeable.place(-x, -y) }
            }
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = bleed, vertical = rise)
            .testTag("quota.strip"),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        chips.forEach { (id, textPair, lowest) ->
            val (title, summary) = textPair
            Row(
                modifier = Modifier
                    .shadow(8.dp, CircleShape, ambientColor = MobileDesign.Shadow, spotColor = MobileDesign.Shadow)
                    .clip(CircleShape)
                    .background(MobileDesign.Canvas)
                    .border(1.dp, MobileDesign.Line, CircleShape)
                    .clickable(onClick = onOpenDetail)
                    .padding(horizontal = 12.dp, vertical = 8.dp)
                    .testTag("quota.chip.$id"),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                Box(
                    Modifier
                        .size(7.dp)
                        .background(quotaStatusColor(lowest), CircleShape),
                )
                Text(
                    title,
                    color = MobileDesign.Ink,
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                )
                Text(
                    summary,
                    color = MobileDesign.Muted,
                    style = MaterialTheme.typography.labelMedium,
                    maxLines = 1,
                )
            }
        }
    }
}

/** Full remaining-quota and reset-time card for one Mac. */
@Composable
fun QuotaDetailCard(
    hostName: String?,
    snapshot: AgentQuotaSnapshot,
    modifier: Modifier = Modifier,
) {
    val timeFormatter = remember { DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT) }
    FloatingSurface(modifier = modifier, contentPadding = PaddingValues(16.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (hostName != null) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Icon(Icons.Rounded.Computer, contentDescription = null, tint = MobileDesign.Muted, modifier = Modifier.size(18.dp))
                        Text(hostName, color = MobileDesign.Ink, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                    }
                } else {
                    Text(stringResource(R.string.quota_title), color = MobileDesign.Ink, style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
                }
                Spacer(Modifier.weight(1f))
                snapshot.collectedAt?.let { collected ->
                    val formatted = collected.atZone(ZoneId.systemDefault()).format(timeFormatter)
                    Text(formatted, color = MobileDesign.Muted, style = MaterialTheme.typography.labelSmall)
                }
            }

            snapshot.agents.forEachIndexed { index, entry ->
                if (index > 0) {
                    HorizontalDivider(color = MobileDesign.Line)
                }
                QuotaAgentBlock(entry)
            }
        }
    }
}

@Composable
private fun QuotaAgentBlock(entry: AgentQuotaEntry) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(
                displayAgentName(entry.agent),
                color = MobileDesign.Ink,
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold,
            )
            if (entry.billing == "api") {
                Text(
                    stringResource(R.string.quota_billing_api).uppercase(),
                    color = MobileDesign.Ink,
                    fontSize = 10.sp,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier
                        .background(MobileDesign.Soft, CircleShape)
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
            entry.planTier?.takeIf { it.isNotBlank() }?.let { tier ->
                Text(
                    tier.uppercase(),
                    color = MobileDesign.Muted,
                    fontSize = 10.sp,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier
                        .background(MobileDesign.Soft, CircleShape)
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
            Spacer(Modifier.weight(1f))
            entry.updatedAt?.let { updated ->
                val rel = DateUtils.getRelativeTimeSpanString(
                    updated.toEpochMilli(),
                    System.currentTimeMillis(),
                    DateUtils.MINUTE_IN_MILLIS,
                    DateUtils.FORMAT_ABBREV_RELATIVE,
                ).toString()
                Text(rel, color = MobileDesign.Muted, style = MaterialTheme.typography.labelSmall)
            }
        }

        if (entry.windows.isEmpty()) {
            val message = when {
                entry.billing == "api" -> stringResource(R.string.quota_api_note)
                entry.agent == "claude" || entry.agent == "antigravity" -> {
                    if (entry.statuslineInstalled == true) stringResource(R.string.quota_waiting)
                    else stringResource(R.string.quota_setup_hint)
                }
                else -> stringResource(R.string.quota_codex_empty)
            }
            Text(message, color = MobileDesign.Muted, style = MaterialTheme.typography.bodySmall)
        } else {
            val overallTitle = stringResource(R.string.quota_group_overall)
            val thirdPartyTitle = stringResource(R.string.quota_pool_third_party)
            val groups = groupQuotaWindows(entry.windows, overallTitle, thirdPartyTitle)
            val showHeaders = groups.count { it.first != "credits" } > 1
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                groups.forEach { (_, pair) ->
                    val (heading, windows) = pair
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (showHeaders && heading != null) {
                            Text(
                                heading,
                                color = MobileDesign.Muted,
                                style = MaterialTheme.typography.labelSmall,
                                fontWeight = FontWeight.SemiBold,
                            )
                        }
                        windows.forEach { window ->
                            QuotaWindowRow(window, insideGroup = showHeaders && heading != null, thirdPartyTitle = thirdPartyTitle)
                        }
                    }
                }
            }
        }
    }
}

private fun groupQuotaWindows(
    windows: List<AgentQuotaWindow>,
    overallTitle: String,
    thirdPartyTitle: String,
): List<Pair<String, Pair<String?, List<AgentQuotaWindow>>>> {
    val order = mutableListOf<String>()
    val titles = mutableMapOf<String, String?>()
    val buckets = mutableMapOf<String, MutableList<AgentQuotaWindow>>()
    for (window in windows) {
        val key: String
        val title: String?
        if (window.scope == "credits") {
            key = "credits"
            title = null
        } else if (!window.model.isNullOrBlank()) {
            key = "model:${window.model.lowercase()}"
            title = if (window.model.equals("3p", ignoreCase = true) || window.model.equals("third-party", ignoreCase = true)) thirdPartyTitle else window.model
        } else {
            key = "overall"
            title = overallTitle
        }
        if (key !in buckets) {
            order.add(key)
            titles[key] = title
            buckets[key] = mutableListOf()
        }
        buckets[key]!!.add(window)
    }
    return order.map { key -> key to (titles[key] to buckets[key]!!.toList()) }
}

@Composable
private fun QuotaWindowRow(window: AgentQuotaWindow, insideGroup: Boolean, thirdPartyTitle: String) {
    val label = when {
        window.scope == "credits" -> stringResource(R.string.quota_window_credits)
        (insideGroup || window.model.isNullOrBlank()) && window.scope == "five_hour" -> stringResource(R.string.quota_window_five_hour)
        (insideGroup || window.model.isNullOrBlank()) && window.scope == "weekly" -> stringResource(R.string.quota_window_weekly)
        !window.model.isNullOrBlank() -> {
            val pool = if (window.model.equals("3p", ignoreCase = true) || window.model.equals("third-party", ignoreCase = true)) thirdPartyTitle else window.model
            when (window.scope) {
                "five_hour" -> "$pool 5h"
                "weekly" -> "$pool 7d"
                else -> window.label
            }
        }
        else -> window.label
    }
    Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                label,
                color = MobileDesign.Ink,
                style = MaterialTheme.typography.bodySmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            when {
                window.remainingPercent != null -> {
                    Text(
                        stringResource(R.string.quota_remaining_percent, window.remainingPercent.roundToInt()),
                        color = quotaStatusColor(window.remainingPercent),
                        style = MaterialTheme.typography.bodySmall,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
                window.remainingAmount != null -> {
                    val formatted = if (window.remainingAmount >= 100) {
                        String.format("%.0f", window.remainingAmount)
                    } else {
                        String.format("%.1f", window.remainingAmount)
                    }
                    Text(
                        formatted,
                        color = MobileDesign.Muted,
                        style = MaterialTheme.typography.bodySmall,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
        }

        window.remainingPercent?.let { remaining ->
            val fraction = (remaining / 100.0).coerceIn(0.0, 1.0).toFloat()
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(5.dp)
                    .clip(CircleShape)
                    .background(MobileDesign.Line),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth(fraction.coerceAtLeast(0.02f))
                        .fillMaxHeight()
                        .clip(CircleShape)
                        .background(quotaStatusColor(remaining)),
                )
            }
        }

        window.resetsAt?.takeIf { it.epochSecond > 86_400L }?.let { resetsAt ->
            Text(
                formatResetLine(resetsAt),
                color = MobileDesign.Muted,
                style = MaterialTheme.typography.labelSmall,
            )
        }
    }
}

@Composable
private fun formatResetLine(resetsAt: Instant): String {
    val zone = ZoneId.systemDefault()
    val zoned = resetsAt.atZone(zone)
    val today = LocalDate.now(zone)
    val timeText = if (zoned.toLocalDate() == today) {
        zoned.format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))
    } else {
        zoned.format(DateTimeFormatter.ofLocalizedDateTime(FormatStyle.SHORT, FormatStyle.SHORT))
    }
    val remaining = Duration.between(Instant.now(), resetsAt)
    if (remaining.isNegative || remaining.isZero) {
        return stringResource(R.string.quota_resets_at, timeText)
    }
    val totalMinutes = remaining.toMinutes()
    val days = totalMinutes / (24 * 60)
    val hours = (totalMinutes % (24 * 60)) / 60
    val minutes = totalMinutes % 60
    val countdown = when {
        days > 0 && hours > 0 -> "${days}d ${hours}h"
        days > 0 -> "${days}d"
        hours > 0 && minutes > 0 -> "${hours}h ${minutes}m"
        hours > 0 -> "${hours}h"
        else -> "${minutes.coerceAtLeast(1)}m"
    }
    return stringResource(R.string.quota_resets_at_countdown, timeText, countdown)
}

/** Full-screen modal sheet displaying remaining quota and reset times across Macs. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun QuotaSheet(
    snapshots: List<Triple<String, String, AgentQuotaSnapshot>>,
    onRefresh: () -> Unit,
    onDismiss: () -> Unit,
) {
    var refreshing by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { onRefresh() }
    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Surface(
            modifier = Modifier.fillMaxSize(),
            color = MobileDesign.Canvas,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .windowInsetsPadding(WindowInsets.safeDrawing),
            ) {
                WhitePageHeader(
                    title = stringResource(R.string.quota_title),
                    dismissal = PageDismissal.Close,
                    onDismiss = onDismiss,
                )
                PullToRefreshBox(
                    isRefreshing = refreshing,
                    onRefresh = {
                        refreshing = true
                        onRefresh()
                        refreshing = false
                    },
                    modifier = Modifier.weight(1f).fillMaxWidth(),
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .verticalScroll(rememberScrollState())
                            .padding(MobileDesign.PageInset),
                        verticalArrangement = Arrangement.spacedBy(MobileDesign.SectionGap),
                    ) {
                        if (snapshots.isEmpty()) {
                            FloatingSurface(contentPadding = PaddingValues(16.dp)) {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    Text(
                                        stringResource(R.string.quota_unavailable),
                                        color = MobileDesign.Ink,
                                        style = MaterialTheme.typography.titleSmall,
                                        fontWeight = FontWeight.SemiBold,
                                    )
                                    Text(
                                        stringResource(R.string.quota_note),
                                        color = MobileDesign.Muted,
                                        style = MaterialTheme.typography.bodySmall,
                                    )
                                }
                            }
                        } else {
                            snapshots.forEach { (_, hostName, snapshot) ->
                                QuotaDetailCard(
                                    hostName = if (snapshots.size > 1) hostName else null,
                                    snapshot = snapshot,
                                )
                            }
                            Text(
                                stringResource(R.string.quota_note),
                                color = MobileDesign.Muted,
                                style = MaterialTheme.typography.bodySmall,
                                modifier = Modifier.padding(horizontal = 4.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}
