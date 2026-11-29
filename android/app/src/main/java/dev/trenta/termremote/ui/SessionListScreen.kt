package dev.trenta.termremote.ui

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.layout.layout
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Computer
import androidx.compose.material.icons.rounded.HourglassEmpty
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.Menu
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.draw.clip
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.trenta.termremote.ui.components.FloatingCircleButton
import dev.trenta.termremote.R
import dev.trenta.termremote.data.AgentQuotaSnapshot
import dev.trenta.termremote.data.FeedItem
import dev.trenta.termremote.model.SessionItem
import dev.trenta.termremote.model.SessionRecency
import dev.trenta.termremote.model.SessionTrailing
import dev.trenta.termremote.ui.components.FloatingSurface
import dev.trenta.termremote.ui.components.Pill
import dev.trenta.termremote.ui.components.SessionRow
import dev.trenta.termremote.ui.components.StatusDot
import dev.trenta.termremote.ui.components.WorkingIndicator
import dev.trenta.termremote.ui.theme.MobileDesign

/** Everything the list needs to render, independent of how it is hosted. */
data class SessionListModel(
    val sessions: List<SessionItem>,
    val hosts: List<Pair<String, String>> = emptyList(),
    val hostFilter: String? = null,
    val workspaces: Map<String, String> = emptyMap(),
    val workspaceFilter: String? = null,
    val query: String = "",
    val sortByTime: Boolean = false,
    val statusFilter: Int = 0,
    val collapsed: Set<String> = emptySet(),
    val pending: List<FeedItem> = emptyList(),
    /** Pending count from the last background pass, when no live list is loaded yet. */
    val pendingCount: Int = 0,
    val cachedAt: Long? = null,
    /** A new-conversation wait, shown on the list after the start page closes. */
    val notice: String? = null,
    val loading: Boolean = false,
    val error: String? = null,
    val canStart: Boolean = false,
    val selectedID: String? = null,
    /** Per-Mac reachability, for the tab's status dot. */
    val hostReachable: Map<String, Boolean?> = emptyMap(),
    /** False when no Mac granted conversationRead; the list then has no readable state. */
    val canReadConversations: Boolean = true,
    /** Each Mac's last read error, shown under its own Mac. */
    val hostErrors: Map<String, String> = emptyMap(),
    /** Each Mac's own workspace titles, kept while a read fails. */
    val hostWorkspaces: Map<String, Map<String, String>> = emptyMap(),
    /** Each Mac's ConversationStart grant. */
    val hostCanStart: Map<String, Boolean> = emptyMap(),
    /** Macs whose read is still in flight. */
    val hostConnecting: Map<String, Boolean> = emptyMap(),
    /** Live pending Feed items per Mac. */
    val hostPending: Map<String, Int> = emptyMap(),
    /** Stored pending counts, used only for Macs that are not answering. */
    val hostCachedPending: Map<String, Int> = emptyMap(),
    /** Passively collected remaining quota snapshots per Mac. */
    val hostQuotas: Map<String, AgentQuotaSnapshot> = emptyMap(),
)

/** The interactions the list offers; each one is owned by the shell. */
data class SessionListActions(
    val onSelect: (SessionItem) -> Unit = {},
    val onOpenFeed: () -> Unit = {},
    val onStart: (() -> Unit)? = null,
    /** Starts a conversation directly in one workspace. */
    val onStartInWorkspace: ((String) -> Unit)? = null,
    val onRefresh: () -> Unit = {},
    /** The title menu redials every Mac, while a pull only redials dropped ones. */
    val onReconnect: () -> Unit = {},
    val onAddMac: () -> Unit = {},
    val onSearch: (String) -> Unit = {},
    val onSort: (Boolean) -> Unit = {},
    val onHost: (String?) -> Unit = {},
    val onWorkspace: (String?) -> Unit = {},
    val onStatus: (Int) -> Unit = {},
    val onToggleGroup: (String) -> Unit = {},
    val onConnection: () -> Unit = {},
    /** Opens the Feed scoped to one Mac. */
    val onOpenFeedHost: ((String) -> Unit)? = null,
    val onOpenSidebar: () -> Unit = {},
    /** Long-press drag on a Mac pill: move the first Mac before the second. */
    val onMoveHost: (String, String) -> Unit = { _, _ -> },
    /** Entering the list re-reads once, quietly; the Macs' dots then say who answered. */
    val onAppear: () -> Unit = {},
    /** Refreshes remaining quota snapshots across Macs. */
    val onRefreshQuotas: () -> Unit = {},
)

@Composable
fun SessionListScreen(
    model: SessionListModel,
    actions: SessionListActions,
    modifier: Modifier = Modifier,
    dense: Boolean = false,
    compact: Boolean = true,
) {
    SessionListContent(model, actions, modifier.fillMaxSize(), dense = dense, compact = compact)
}

/**
 * The left drawer is the whole conversation tree, not just a workspace picker:
 * search and sort at the top, workspace groups with their sessions, then every
 * Mac with its own connection page.
 */
@Composable
fun DrawerContent(
    model: SessionListModel,
    actions: SessionListActions,
    onSelectSession: (SessionItem) -> Unit,
    onHostConnection: (String) -> Unit,
    closed: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var searching by remember { mutableStateOf(model.query.isNotBlank()) }
    var sortOpen by remember { mutableStateOf(false) }
    val selected = model.selectedID
    val otherTitle = stringResource(R.string.sessions_other)
    val expandedLabel = stringResource(R.string.common_expanded)
    val collapsedLabel = stringResource(R.string.common_collapsed)
    // The reminder follows the selected Mac, never another Mac's queue.
    val visiblePending = model.pending.filter { model.hostFilter == null || it.hostID == model.hostFilter }
    // Live counts per Mac, plus the stored count only for a Mac that is not answering.
    val cachedPending = model.hostCachedPending
        .filterKeys { model.hostFilter == null || it == model.hostFilter }
        .filterKeys { model.hostReachable[it] != true }
        .values.sum()
    val pendingCount = if (model.hostFilter == null) {
        model.hostPending.values.sum() + cachedPending
    } else {
        (model.hostPending[model.hostFilter] ?: visiblePending.size) + cachedPending
    }
    val pendingQueues = visiblePending.groupBy { it.hostID }
        .map { (id, items) -> Triple(id, items.first().hostName, items.size) }
    val query = model.query.trim()
    val filtered = model.sessions
        .filter { model.hostFilter == null || it.hostKey == null || it.hostKey == model.hostFilter }
        // A conversation `/clear` replaced is listed only while the Archive is chosen.
        .filter { (it.clearedAt != null) == (model.statusFilter == ARCHIVE_FILTER) }
        .filter {
            query.isEmpty() || it.title.contains(query, ignoreCase = true) ||
                it.agent.contains(query, ignoreCase = true) ||
                it.cwd.orEmpty().contains(query, ignoreCase = true)
        }
        .sortedWith(
            compareByDescending<SessionItem> { it.updatedAt?.toEpochMilli() ?: Long.MIN_VALUE }
                .thenByDescending { it.writable }
                .thenBy(remember { java.text.Collator.getInstance() }) { it.title },
        )
    Column(modifier.background(MobileDesign.Canvas).windowInsetsPadding(WindowInsets.safeDrawing).testTag("sessions.drawer")) {
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = MobileDesign.PageInset).padding(top = 12.dp, bottom = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(stringResource(R.string.app_name), color = MobileDesign.Ink, style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f))
            Box {
                Box(
                    modifier = Modifier.size(44.dp).clip(CircleShape).clickable { sortOpen = true },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Rounded.MoreVert,
                        contentDescription = stringResource(R.string.sessions_sort),
                        tint = MobileDesign.Muted,
                        modifier = Modifier.size(20.dp),
                    )
                }
                DropdownMenu(expanded = sortOpen, onDismissRequest = { sortOpen = false }) {
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.sessions_sort_workspace)) },
                        trailingIcon = if (!model.sortByTime) ({ Icon(Icons.Rounded.Check, contentDescription = null) }) else null,
                        onClick = { sortOpen = false; actions.onSort(false) },
                    )
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.sessions_sort_time)) },
                        trailingIcon = if (model.sortByTime) ({ Icon(Icons.Rounded.Check, contentDescription = null) }) else null,
                        onClick = { sortOpen = false; actions.onSort(true) },
                    )
                }
            }
            Box(
                modifier = Modifier.size(44.dp).clip(CircleShape).clickable { searching = true },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Rounded.Search,
                    contentDescription = stringResource(R.string.common_search),
                    tint = MobileDesign.Muted,
                    modifier = Modifier.size(20.dp),
                )
            }
        }
        if (searching) {
            SessionSearchField(
                query = model.query,
                onChange = actions.onSearch,
                onClose = { searching = false; actions.onSearch("") },
                modifier = Modifier.padding(horizontal = MobileDesign.PageInset, vertical = 4.dp),
            )
        }
        LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 12.dp)) {
            if (model.sortByTime) {
                if (filtered.isNotEmpty()) {
                    item {
                        Text(
                            stringResource(R.string.sessions_recent),
                            color = MobileDesign.Ink,
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                        )
                    }
                }
                items(filtered, key = { it.hostKey.orEmpty() + ":" + it.id }) { session ->
                    DrawerSessionRow(
                        session = session,
                        selected = session.hostKey.orEmpty() + ":" + session.id == selected,
                        showMac = model.hosts.size > 1,
                        onClick = { onSelectSession(session) },
                    )
                }
            } else {
                val grouped = filtered
                    .groupBy { (it.hostKey.orEmpty() + "|" + it.workspaceKey).lowercase() }
                    .values
                    .sortedByDescending { rows -> rows.maxOfOrNull { it.updatedAt?.toEpochMilli() ?: Long.MIN_VALUE } ?: Long.MIN_VALUE }
                grouped.forEach { rows ->
                    val workspaceID = rows.first().workspaceKey
                    val key = "drawer-" + rows.first().hostKey.orEmpty() + "-" + workspaceID
                    val open = query.isNotEmpty() || !model.collapsed.contains(key)
                    val title = if (workspaceID.isEmpty()) {
                        otherTitle
                    } else {
                        model.workspaces.entries.firstOrNull { it.key.equals(workspaceID, true) }?.value
                            ?: rows.first().title
                    }
                    item(key = key) {
                        Row(
                            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable { actions.onToggleGroup(key) }.padding(horizontal = 8.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Icon(
                                if (workspaceID.isEmpty()) Icons.Rounded.Schedule else Icons.Rounded.Computer,
                                contentDescription = null,
                                tint = MobileDesign.Muted,
                                modifier = Modifier.size(16.dp),
                            )
                            Text(title, color = MobileDesign.Ink, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(rows.size.toString(), color = MobileDesign.Muted, style = MaterialTheme.typography.labelMedium)
                            Icon(
                                if (open) Icons.Rounded.KeyboardArrowDown else Icons.Rounded.ChevronRight,
                                contentDescription = if (open) stringResource(R.string.common_collapse) else stringResource(R.string.common_expand),
                                tint = MobileDesign.Muted,
                                modifier = Modifier.size(16.dp),
                            )
                        }
                    }
                    if (open) {
                        items(rows, key = { it.hostKey.orEmpty() + ":" + it.id }) { session ->
                            DrawerSessionRow(
                                session = session,
                                selected = session.hostKey.orEmpty() + ":" + session.id == selected,
                                showMac = model.hosts.size > 1,
                                onClick = { onSelectSession(session) },
                            )
                        }
                    }
                }
            }
            if (filtered.isEmpty()) {
                item {
                    Text(
                        stringResource(R.string.sessions_no_matching),
                        color = MobileDesign.Muted,
                        style = MaterialTheme.typography.labelMedium,
                        modifier = Modifier.padding(horizontal = 8.dp, vertical = 12.dp),
                    )
                }
            }
        }
        Column(Modifier.fillMaxWidth().padding(horizontal = MobileDesign.PageInset, vertical = 8.dp)) {
            model.hosts.forEach { (id, name) ->
                Row(
                    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).clickable { onHostConnection(id) }.padding(vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Box(
                        Modifier.size(7.dp).background(
                            when (model.hostReachable[id]) {
                                true -> MobileDesign.Good
                                false -> MaterialTheme.colorScheme.error
                                null -> MobileDesign.Muted
                            },
                            androidx.compose.foundation.shape.CircleShape,
                        ),
                    )
                    Icon(Icons.Rounded.Computer, contentDescription = null, tint = MobileDesign.Muted, modifier = Modifier.size(16.dp))
                    Text(name, color = MobileDesign.Ink, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                    if (model.hostReachable[id] == false) {
                        Icon(
                            Icons.Rounded.WifiOff,
                            contentDescription = stringResource(R.string.sessions_unreachable),
                            tint = MaterialTheme.colorScheme.error,
                            modifier = Modifier.size(15.dp),
                        )
                    }
                    Box(
                        modifier = Modifier.size(44.dp).clip(CircleShape).testTag("sessions.host.settings.$id").clickable { onHostConnection(id) },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            Icons.Rounded.Settings,
                            contentDescription = stringResource(R.string.sessions_connection),
                            tint = MobileDesign.Muted,
                            modifier = Modifier.size(17.dp),
                        )
                    }
                }
            }
            Row(
                modifier = Modifier.testTag("sessions.add_mac").clip(RoundedCornerShape(8.dp)).clickable { actions.onAddMac() }.padding(vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Icon(Icons.Rounded.Add, contentDescription = null, tint = MobileDesign.Accent, modifier = Modifier.size(16.dp))
                Text(
                    stringResource(R.string.sessions_add_mac),
                    color = MobileDesign.Accent,
                    style = MaterialTheme.typography.labelMedium,
                )
            }
        }
    }
}

/** One conversation inside the drawer, indented under its workspace. */
/** The fold under a list's recent conversations: it names how many earlier ones it holds and opens them in place. */
@Composable
private fun EarlierRow(count: Int, open: Boolean, key: String, modifier: Modifier = Modifier, onToggle: () -> Unit) {
    val expanded = stringResource(R.string.common_expanded)
    val collapsed = stringResource(R.string.common_collapsed)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .testTag("sessions.earlier.$key")
            .semantics(mergeDescendants = true) { stateDescription = if (open) expanded else collapsed }
            .clip(RoundedCornerShape(12.dp))
            .clickable(onClick = onToggle)
            .padding(vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            if (open) stringResource(R.string.sessions_earlier_hide) else pluralStringResource(R.plurals.sessions_earlier_show, count, count),
            color = MobileDesign.Muted,
            style = MaterialTheme.typography.labelLarge,
        )
        Icon(
            if (open) Icons.Rounded.KeyboardArrowUp else Icons.Rounded.KeyboardArrowDown,
            contentDescription = null,
            tint = MobileDesign.Muted,
            modifier = Modifier.size(16.dp),
        )
    }
}

@Composable
private fun DrawerSessionRow(
    session: SessionItem,
    selected: Boolean,
    showMac: Boolean,
    onClick: () -> Unit,
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val age = session.updatedAt?.let {
        android.text.format.DateUtils.getRelativeTimeSpanString(
            it.toEpochMilli(),
            System.currentTimeMillis(),
            android.text.format.DateUtils.MINUTE_IN_MILLIS,
            android.text.format.DateUtils.FORMAT_ABBREV_RELATIVE,
        ).toString()
    } ?: session.age
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 16.dp)
            .clip(androidx.compose.foundation.shape.RoundedCornerShape(10.dp))
            .background(if (selected) MobileDesign.AccentSoft else MobileDesign.Canvas)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(session.title, color = MobileDesign.Ink, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            val label = when (session.trailing) {
                SessionTrailing.Resumable -> stringResource(R.string.common_resumable)
                SessionTrailing.Locked -> stringResource(R.string.common_read_only)
                else -> null
            }
            Text(
                listOfNotNull(session.agent, if (session.source == "rex") "Rex" else null, if (session.kind == "terminal") "Terminal" else null, session.hostName.takeIf { showMac }, age, label).filter { it.isNotBlank() }.joinToString(" · "),
                color = MobileDesign.Muted,
                style = MaterialTheme.typography.labelMedium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (session.working) WorkingIndicator(size = 12.dp)
    }
}

@Composable
private fun DrawerRow(title: String, count: Int, selected: Boolean, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(androidx.compose.foundation.shape.RoundedCornerShape(12.dp))
            .background(if (selected) MobileDesign.AccentSoft else MobileDesign.Canvas)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(Icons.Rounded.Folder, contentDescription = null, tint = MobileDesign.Muted, modifier = Modifier.size(16.dp))
        Text(title, color = MobileDesign.Ink, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        Text(count.toString(), color = MobileDesign.Muted, style = MaterialTheme.typography.labelMedium)
    }
}

@Composable
fun SessionBrowserPane(
    model: SessionListModel,
    actions: SessionListActions,
    modifier: Modifier = Modifier,
    onCollapseSidebar: (() -> Unit)? = null,
) {
    SessionListContent(
        model,
        actions,
        modifier.fillMaxHeight(),
        dense = false,
        compact = false,
        onCollapseSidebar = onCollapseSidebar,
    )
}

@OptIn(ExperimentalMaterial3Api::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun SessionListContent(
    model: SessionListModel,
    actions: SessionListActions,
    modifier: Modifier,
    dense: Boolean,
    compact: Boolean,
    onCollapseSidebar: (() -> Unit)? = null,
) {
    var searching by remember { mutableStateOf(false) }
    // Entering the list re-reads once, as the iPhone's `.task` does; this is also
    // what fills the Macs' status dots when the app resumes on this page.
    androidx.compose.runtime.LaunchedEffect(Unit) {
        if (!model.loading) actions.onAppear()
    }
    // Only a pull shows the refresh spinner; background refreshes stay quiet.
    var pullRefreshing by remember { mutableStateOf(false) }
    var aboutOpen by remember { mutableStateOf(false) }
    var quotaOpen by remember { mutableStateOf(false) }
    androidx.compose.runtime.LaunchedEffect(model.loading) {
        if (!model.loading) pullRefreshing = false
    }
    // Relative times re-read the clock, so "3m ago" becomes "4m ago" without a refresh.
    var now by remember { mutableStateOf(System.currentTimeMillis()) }
    androidx.compose.runtime.LaunchedEffect(Unit) {
        while (true) {
            kotlinx.coroutines.delay(30_000)
            now = System.currentTimeMillis()
        }
    }
    val query = model.query.trim()
    val archive = model.statusFilter == ARCHIVE_FILTER
    val filtered = model.sessions.filter { session ->
        // A conversation `/clear` replaced lives in the Archive alone, out of every other list.
        (session.clearedAt != null) == archive &&
            (model.hostFilter == null || session.hostKey == null || session.hostKey == model.hostFilter) &&
            (model.workspaceFilter == null || session.workspaceKey.equals(model.workspaceFilter, ignoreCase = true)) &&
            (
                query.isEmpty() ||
                    session.title.contains(query, ignoreCase = true) ||
                    session.agent.contains(query, ignoreCase = true) ||
                    session.cwd.orEmpty().contains(query, ignoreCase = true)
                ) &&
            when (model.statusFilter) {
                // "Running" includes a writable session, as on the iPhone; read-only
                // is the absence of write access, including a resumable session.
                1 -> session.working || session.writable
                2 -> !session.writable
                else -> true
            }
    }
    // Newest first, writable before read-only, then by title; equal activity must
    // not depend on whatever order the Bridge happened to return.
    val collator = remember { java.text.Collator.getInstance() }
    // The Archive reads newest clear first.
    val ordered = filtered.sortedWith(
        compareByDescending<SessionItem> { (if (archive) it.clearedAt else it.updatedAt)?.toEpochMilli() ?: Long.MIN_VALUE }
            .thenByDescending { it.writable }
            .thenBy(collator) { it.title },
    )
    // A search or a status filter is the reader looking for something: every match shows, nothing folds.
    val folds = query.isEmpty() && model.statusFilter == 0
    val recency = remember(now) { SessionRecency(java.time.Instant.ofEpochMilli(now)) }
    val multipleHosts = model.hosts.size > 1
    // The Archive is one list in clear order, whatever order the others take.
    val flat = model.sortByTime || archive
    val showMacSections = multipleHosts && !flat
    // Workspace headings disappear once one workspace is explicitly selected.
    val showGroupHeadings = model.workspaceFilter == null && !flat
    val recentTitle = stringResource(R.string.sessions_recent)
    val otherTitle = stringResource(R.string.sessions_other)
    val expandedLabel = stringResource(R.string.common_expanded)
    val collapsedLabel = stringResource(R.string.common_collapsed)
    // The reminder follows the selected Mac, never another Mac's queue.
    val visiblePending = model.pending.filter { model.hostFilter == null || it.hostID == model.hostFilter }
    // Live counts per Mac, plus the stored count only for a Mac that is not answering.
    val cachedPending = model.hostCachedPending
        .filterKeys { model.hostFilter == null || it == model.hostFilter }
        .filterKeys { model.hostReachable[it] != true }
        .values.sum()
    val pendingCount = if (model.hostFilter == null) {
        model.hostPending.values.sum() + cachedPending
    } else {
        (model.hostPending[model.hostFilter] ?: visiblePending.size) + cachedPending
    }
    val pendingQueues = visiblePending.groupBy { it.hostID }
        .map { (id, items) -> Triple(id, items.first().hostName, items.size) }
    // Mac order follows the saved list, not the alphabetical grouping map.
    val hostOrder = model.hosts.map { it.first } + ordered.mapNotNull { it.hostKey }.filter { it !in model.hosts.map { h -> h.first } }
    val byHost = ordered.groupBy { it.hostKey.orEmpty() }
    Column(modifier.background(MobileDesign.Canvas)) {
        if (searching) {
            SessionSearchField(
                query = model.query,
                onChange = actions.onSearch,
                onClose = { searching = false; actions.onSearch("") },
                modifier = Modifier.padding(horizontal = MobileDesign.PageInset, vertical = 8.dp),
            )
        } else {
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = MobileDesign.PageInset, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                if (compact) {
                    FloatingCircleButton(onClick = actions.onOpenSidebar, raised = true) {
                        Icon(Icons.Rounded.Menu, contentDescription = stringResource(R.string.common_sidebar), tint = MobileDesign.Ink)
                    }
                } else if (onCollapseSidebar != null) {
                    // Wide sidebar: the same top-left control as the phone, but it hides the column.
                    FloatingCircleButton(onClick = onCollapseSidebar, raised = true) {
                        Icon(
                            Icons.Rounded.Menu,
                            contentDescription = stringResource(R.string.sessions_collapse_sidebar),
                            tint = MobileDesign.Ink,
                        )
                    }
                }
                Spacer(Modifier.weight(1f))
                SessionTitleMenu(
                    sortByTime = model.sortByTime,
                    pendingCount = maxOf(model.pending.size, model.pendingCount),
                    canStart = model.canStart,
                    onSort = actions.onSort,
                    onFeed = actions.onOpenFeed,
                    onQuota = { quotaOpen = true },
                    onRefresh = actions.onReconnect,
                    onStart = { actions.onStart?.invoke() },
                    onAddMac = actions.onAddMac,
                    onConnection = actions.onConnection,
                    onAbout = { aboutOpen = true },
                    pendingQueues = pendingQueues,
                    onFeedHost = actions.onOpenFeedHost,
                )
                Spacer(Modifier.weight(1f))
                FloatingCircleButton(onClick = { searching = true }) {
                    Icon(Icons.Rounded.Search, contentDescription = stringResource(R.string.common_search), tint = MobileDesign.Ink)
                }
            }
        }
        val visibleQuotas = model.hosts
            .filter { model.hostFilter == null || it.first == model.hostFilter }
            .mapNotNull { (id, name) -> model.hostQuotas[id]?.let { Triple(id, name, it) } }
        if (aboutOpen) AboutSheet(onDismiss = { aboutOpen = false })
        if (quotaOpen) {
            QuotaSheet(
                snapshots = visibleQuotas,
                onRefresh = actions.onRefreshQuotas,
                onDismiss = { quotaOpen = false },
            )
        }
        PullToRefreshBox(
            isRefreshing = pullRefreshing,
            onRefresh = {
                pullRefreshing = true
                actions.onRefresh()
            },
            modifier = Modifier.weight(1f),
        ) {
            Box(Modifier.fillMaxSize()) {
            LazyColumn(
                modifier = Modifier.testTag("sessions.list"),
                contentPadding = PaddingValues(start = MobileDesign.PageInset, end = MobileDesign.PageInset, top = 20.dp, bottom = 24.dp),
                // The iPhone separates session groups by 24 points; only a short
                // window tightens the list.
                verticalArrangement = Arrangement.spacedBy(if (dense) 10.dp else MobileDesign.SectionGap),
            ) {
                if (model.notice != null) {
                    item {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            modifier = Modifier.testTag("sessions.start_notice"),
                        ) {
                            Icon(
                                Icons.Rounded.HourglassEmpty,
                                contentDescription = null,
                                tint = MobileDesign.Muted,
                                modifier = Modifier.size(14.dp),
                            )
                            Text(
                                model.notice,
                                color = MobileDesign.Muted,
                                style = MaterialTheme.typography.labelMedium,
                            )
                        }
                    }
                }
                item {
                    MacTabs(
                        hosts = model.hosts,
                        selected = model.hostFilter,
                        reachable = model.hostReachable,
                        connecting = model.hostConnecting,
                        hostWorkspaces = model.hostWorkspaces,
                        workspaceID = model.workspaceFilter,
                        onWorkspace = { hostID, workspaceID ->
                            actions.onHost(hostID)
                            actions.onWorkspace(workspaceID)
                        },
                        onMoveHost = actions.onMoveHost,
                        onSelect = actions.onHost,
                    )
                }
                if (pendingCount > 0) {
                    item {
                        PendingCard(
                            dense = dense,
                            count = pendingCount,
                            first = visiblePending.firstOrNull()?.title.orEmpty(),
                            onOpen = actions.onOpenFeed,
                            queues = pendingQueues,
                            onOpenHost = actions.onOpenFeedHost,
                        )
                    }
                }
                if (visibleQuotas.any { (_, _, snap) -> snap.agents.any { it.windows.isNotEmpty() } }) {
                    item {
                        QuotaSummaryStrip(
                            snapshots = visibleQuotas,
                            multipleHosts = multipleHosts && model.hostFilter == null,
                            onOpenDetail = { quotaOpen = true },
                        )
                    }
                }
                item {
                    FilterChips(model.statusFilter, actions.onStatus)
                }
                if (!multipleHosts && !flat && model.workspaceFilter == null && model.sessions.isNotEmpty()) {
                    item {
                        Text(
                            stringResource(R.string.sessions_workspaces),
                            color = MobileDesign.Ink,
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.padding(top = 4.dp),
                        )
                    }
                }
                if (flat) {
                    // The iPhone's time order is flat; the Mac name travels in the row.
                    val (recentRows, earlierRows) = if (folds) recency.split(ordered, SessionRecency.TIME_FLOOR) else ordered to emptyList()
                    val earlierKey = "earlier:time"
                    val earlierOpen = model.collapsed.contains(earlierKey)
                    items(if (earlierOpen) ordered else recentRows, key = { it.hostKey.orEmpty() + ":" + it.id }) { session ->
                        SessionRow(
                            session = session,
                            selected = session.hostKey.orEmpty() + ":" + session.id == model.selectedID,
                            nowMillis = now,
                            showMac = multipleHosts && model.hostFilter == null,
                            modifier = Modifier.animateItem(),
                            onClick = { actions.onSelect(session) },
                        )
                    }
                    if (earlierRows.isNotEmpty()) {
                        item(key = earlierKey) { EarlierRow(earlierRows.size, earlierOpen, earlierKey) { actions.onToggleGroup(earlierKey) } }
                    }
                } else {
                    // Without Mac sections the rows still belong to their Mac; the
                    // single-Mac view must read every host bucket, not the empty key.
                    val hostsToRender = if (showMacSections) hostOrder else byHost.keys.toList()
                    hostsToRender.forEach { hostID ->
                        val hostRows = byHost[hostID].orEmpty()
                        if (hostRows.isEmpty()) return@forEach
                        if (showMacSections) {
                            val name = model.hosts.firstOrNull { it.first == hostID }?.second ?: hostRows.first().hostName.orEmpty()
                            val reached = model.hostReachable[hostID]
                            item(key = "mac-$hostID") {
                                Row(
                                    modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Icon(Icons.Rounded.Computer, contentDescription = null, tint = MobileDesign.Muted, modifier = Modifier.size(15.dp))
                                    Text(name, color = MobileDesign.Ink, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
                                    Box(
                                        Modifier.size(7.dp).background(
                                            when (reached) {
                                                true -> MobileDesign.Good
                                                false -> MaterialTheme.colorScheme.error
                                                null -> MobileDesign.Muted
                                            },
                                            CircleShape,
                                        ),
                                    )
                                }
                            }
                        }
                        if (model.workspaceFilter != null || !showGroupHeadings) {
                            val (recentRows, earlierRows) = if (folds) recency.split(hostRows, SessionRecency.WORKSPACE_FLOOR) else hostRows to emptyList()
                            val earlierKey = "earlier:flat-$hostID-${model.workspaceFilter.orEmpty()}"
                            val earlierOpen = model.collapsed.contains(earlierKey)
                            items(if (earlierOpen) hostRows else recentRows, key = { it.hostKey.orEmpty() + ":" + it.id }) { session ->
                                SessionRow(
                                    session = session,
                                    selected = session.hostKey.orEmpty() + ":" + session.id == model.selectedID,
                                    nowMillis = now,
                                    modifier = Modifier.animateItem(),
                                    onClick = { actions.onSelect(session) },
                                )
                            }
                            if (earlierRows.isNotEmpty()) {
                                item(key = earlierKey) { EarlierRow(earlierRows.size, earlierOpen, earlierKey) { actions.onToggleGroup(earlierKey) } }
                            }
                        } else {
                            val groupRows = hostRows.groupBy { it.workspaceKey.lowercase() }
                                .values
                                .sortedByDescending { rows -> rows.maxOfOrNull { it.updatedAt?.toEpochMilli() ?: Long.MIN_VALUE } ?: Long.MIN_VALUE }
                            groupRows.forEach { rows ->
                                val workspaceID = rows.firstOrNull()?.workspaceKey.orEmpty()
                                val unbound = workspaceID.isEmpty()
                                val title = if (unbound) {
                                    otherTitle
                                } else {
                                    model.workspaces.entries.firstOrNull { it.key.equals(workspaceID, true) }?.value
                                        ?: rows.firstOrNull()?.title
                                        ?: workspaceID
                                }
                                val key = "group-$hostID-$workspaceID"
                                val open = query.isNotEmpty() || !model.collapsed.contains(key)
                                item(key = key) {
                                    val expanded = stringResource(R.string.common_expanded)
                                    val collapsed = stringResource(R.string.common_collapsed)
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .testTag("sessions.group.$key")
                                            .semantics(mergeDescendants = true) {
                                                heading()
                                                stateDescription = if (open) expanded else collapsed
                                            }
                                            .clip(RoundedCornerShape(12.dp))
                                            .clickable { actions.onToggleGroup(key) },
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        Icon(
                                            if (unbound) Icons.Rounded.Schedule else Icons.Rounded.Computer,
                                            contentDescription = null,
                                            tint = MobileDesign.Muted,
                                            modifier = Modifier.size(17.dp),
                                        )
                                        Text(title, color = MobileDesign.Ink, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                        Spacer(Modifier.weight(1f))
                                        if (!unbound && actions.onStartInWorkspace != null) {
                                            IconButton(onClick = { actions.onStartInWorkspace?.invoke(workspaceID) }) {
                                                Icon(
                                                    Icons.Rounded.Add,
                                                    contentDescription = stringResource(R.string.sessions_new_session),
                                                    tint = MobileDesign.Muted,
                                                    modifier = Modifier.size(17.dp),
                                                )
                                            }
                                        }
                                        val rotation by androidx.compose.animation.core.animateFloatAsState(
                                            targetValue = if (open) 0f else -90f,
                                            animationSpec = androidx.compose.animation.core.tween(180),
                                            label = "groupChevron",
                                        )
                                        Icon(
                                            Icons.Rounded.KeyboardArrowDown,
                                            contentDescription = if (open) stringResource(R.string.common_collapse) else stringResource(R.string.common_expand),
                                            tint = MobileDesign.Muted,
                                            modifier = Modifier.size(16.dp).rotate(rotation),
                                        )
                                    }
                                }
                                if (open) {
                                    val (recentRows, earlierRows) = if (folds) recency.split(rows, SessionRecency.WORKSPACE_FLOOR) else rows to emptyList()
                                    val earlierKey = "earlier:$key"
                                    val earlierOpen = model.collapsed.contains(earlierKey)
                                    items(if (earlierOpen) rows else recentRows, key = { it.hostKey.orEmpty() + ":" + it.id }) { session ->
                                        SessionRow(
                                            session = session,
                                            selected = session.hostKey.orEmpty() + ":" + session.id == model.selectedID,
                                            nowMillis = now,
                                            modifier = Modifier.animateItem().padding(start = 34.dp),
                                            onClick = { actions.onSelect(session) },
                                        )
                                    }
                                    if (earlierRows.isNotEmpty()) {
                                        item(key = earlierKey) {
                                            EarlierRow(earlierRows.size, earlierOpen, earlierKey, Modifier.padding(start = 34.dp)) { actions.onToggleGroup(earlierKey) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                if (filtered.isEmpty() && !model.loading && model.error == null) {
                    item {
                        Text(
                            text = when {
                                !model.canReadConversations -> stringResource(R.string.sessions_no_permission)
                                model.sessions.isEmpty() -> stringResource(R.string.sessions_no_sessions)
                                archive && query.isEmpty() -> stringResource(R.string.sessions_archive_empty)
                                else -> stringResource(R.string.sessions_no_matching)
                            },
                            color = MobileDesign.Muted,
                            style = MaterialTheme.typography.labelMedium,
                        )
                    }
                }
            }
            // The first read covers the list rather than pushing its controls down.
            if (model.loading && model.sessions.isEmpty()) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    WorkingIndicator()
                }
            }
            }
        }
    }
}

/** The status filter that shows the conversations `/clear` replaced, and only those. */
private const val ARCHIVE_FILTER = 3

@Composable
private fun FilterChips(selected: Int, onSelect: (Int) -> Unit) {
    // A scrolling row clips to its bounds, which cut off the selected pill's shadow. The row reaches into the page
    // inset and a little above and below, with that room given back as padding, so the pills stay where they were.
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
            .testTag("sessions.filters"),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        listOf(
            stringResource(R.string.sessions_filter_all),
            stringResource(R.string.sessions_filter_working),
            stringResource(R.string.sessions_filter_read_only),
            stringResource(R.string.sessions_filter_archived),
        ).forEachIndexed { index, label ->
            Pill(
                text = label,
                modifier = Modifier.testTag("sessions.filter.$index"),
                selected = index == selected,
                onClick = { onSelect(index) },
            )
        }
    }
}

@Composable
private fun PendingCard(
    dense: Boolean = false,
    count: Int = 0,
    first: String = "",
    onOpen: () -> Unit = {},
    queues: List<Triple<String, String, Int>> = emptyList(),
    onOpenHost: ((String) -> Unit)? = null,
) {
    var menu by remember { mutableStateOf(false) }
    val perHost = queues.size > 1 && onOpenHost != null
    FloatingSurface(
        modifier = Modifier.testTag("sessions.pending"),
        contentPadding = PaddingValues(horizontal = 14.dp, vertical = if (dense) 10.dp else 14.dp),
        onClick = { if (perHost) menu = true else onOpen() },
    ) {
        Row(
            modifier = Modifier.semantics(mergeDescendants = true) {},
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier.size(if (dense) 28.dp else 34.dp).background(MobileDesign.AccentSoft, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Rounded.Notifications,
                    contentDescription = null,
                    tint = MobileDesign.Accent,
                    modifier = Modifier.size(if (dense) 15.dp else 17.dp),
                )
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(stringResource(R.string.sessions_pending_waiting, count), color = MobileDesign.Ink, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                if (!dense && first.isNotBlank()) {
                    Text(first, color = MobileDesign.Muted, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = MobileDesign.Muted, modifier = Modifier.size(18.dp))
        }
        // Several Macs each have their own queue; the reminder opens the one chosen.
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            queues.filter { it.third > 0 }.forEach { (id, name, hostCount) ->
                DropdownMenuItem(
                    text = { Text("$name · $hostCount", color = MobileDesign.Ink, style = MaterialTheme.typography.bodyMedium) },
                    onClick = { menu = false; onOpenHost?.invoke(id) },
                )
            }
        }
    }
}
