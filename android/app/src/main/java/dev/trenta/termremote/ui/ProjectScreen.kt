package dev.trenta.termremote.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Code
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.trenta.termremote.R
import dev.trenta.termremote.adaptive.PaneLayoutPolicy
import dev.trenta.termremote.data.ProjectChange
import dev.trenta.termremote.data.ProjectFileEntry
import dev.trenta.termremote.data.ProjectText
import dev.trenta.termremote.ui.components.WorkingIndicator
import dev.trenta.termremote.ui.markdown.MarkdownText
import dev.trenta.termremote.ui.theme.MobileDesign

private const val LIST_WIDTH_DP = 240

/** A conversation's project explorer: compact header, parent-up navigation, and full-bleed file viewing. */
@Composable
fun ProjectScreen(
    title: String,
    changes: List<ProjectChange>,
    selectedPath: String?,
    text: ProjectText?,
    loading: Boolean,
    error: String?,
    onBack: () -> Unit,
    onSelect: (String) -> Unit,
    modifier: Modifier = Modifier,
    directoryPath: String = "",
    directoryEntries: List<ProjectFileEntry> = emptyList(),
    directoryTruncated: Boolean = false,
    openedFrom: String = "files",
    rendered: Boolean = true,
    onSetRendered: (Boolean) -> Unit = {},
    onOpenDirectory: (String) -> Unit = {},
    onOpenParentDirectory: () -> Unit = {},
    onNavigateUp: () -> Unit = onOpenParentDirectory,
    onOpenPath: ((String) -> Unit)? = null,
    onRefresh: (() -> Unit)? = null,
    /** `files`, `changes`, `diff` or `file`; the page keeps the reader's choice across visits. */
    mode: String = "files",
    inputPath: String = "",
    onPathChange: (String) -> Unit = {},
    onOpenPathInput: () -> Unit = {},
    onShowFiles: () -> Unit = {},
    onShowChanges: () -> Unit = {},
    onShowDiff: () -> Unit = {},
) {
    val clipboard = androidx.compose.ui.platform.LocalClipboardManager.current
    val context = androidx.compose.ui.platform.LocalContext.current
    var showPathBar by remember { mutableStateOf(false) }

    val activeFilePath = selectedPath?.takeIf { it.isNotEmpty() } ?: text?.path.orEmpty()
    val fileFormat = remember(activeFilePath, mode) {
        if (mode == "file") ProjectFileFormat.detectPath(activeFilePath) else ProjectFileFormat.Plain
    }
    val canNavigateUp = when (mode) {
        "file" -> true
        "diff" -> !selectedPath.isNullOrEmpty()
        "files" -> directoryPath.isNotEmpty()
        else -> false
    }

    val copyAction: (() -> Unit)? = text?.text?.takeIf { it.isNotEmpty() }?.let { body ->
        { clipboard.setText(androidx.compose.ui.text.AnnotatedString(body)) }
    }
    val shareAction: (() -> Unit)? = text?.text?.takeIf { it.isNotEmpty() }?.let { body ->
        {
            val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(android.content.Intent.EXTRA_TEXT, body)
            }
            context.startActivity(
                android.content.Intent.createChooser(send, null)
                    .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }

    Column(
        modifier
            .fillMaxSize()
            .background(MobileDesign.Canvas)
            .windowInsetsPadding(WindowInsets.safeDrawing),
    ) {
        CompactProjectHeader(
            mode = mode,
            activeFilePath = activeFilePath,
            fileFormat = fileFormat,
            rendered = rendered,
            loading = loading,
            showPathBar = showPathBar,
            onBack = onBack,
            onShowFiles = onShowFiles,
            onShowChanges = onShowChanges,
            onShowDiff = onShowDiff,
            onToggleRendered = { onSetRendered(!rendered) },
            onTogglePathBar = { showPathBar = !showPathBar },
            onCopy = copyAction,
            onShare = shareAction,
            onRefresh = onRefresh,
        )

        if (showPathBar) {
            InlinePathBar(
                inputPath = inputPath,
                onPathChange = onPathChange,
                onSubmit = {
                    if (inputPath.isNotBlank()) {
                        showPathBar = false
                        onOpenPathInput()
                    }
                },
                onClose = { showPathBar = false },
            )
        }

        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
            val compact = minOf(maxWidth, maxHeight).value < PaneLayoutPolicy.COMPACT_MAX_DP
            Column(Modifier.fillMaxSize()) {
                if (compact && canNavigateUp) {
                    ParentNavigationStrip(
                        mode = mode,
                        openedFrom = openedFrom,
                        directoryPath = directoryPath,
                        activeFilePath = activeFilePath,
                        fileFormat = fileFormat,
                        truncated = text?.truncated == true,
                        onNavigateUp = onNavigateUp,
                        onOpenDirectory = onOpenDirectory,
                    )
                }
                HorizontalDivider(thickness = 0.5.dp, color = MobileDesign.Line)

                if (error != null) {
                    Text(
                        error,
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodySmall,
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 8.dp),
                    )
                }

                Box(Modifier.weight(1f).fillMaxWidth()) {
                    val emptyLoading = loading && ((mode == "files" && directoryEntries.isEmpty()) || (mode == "changes" && changes.isEmpty()))
                    if (emptyLoading) {
                        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            WorkingIndicator()
                        }
                    } else if (compact) {
                        CompactProjectBody(
                            changes = changes,
                            directoryEntries = directoryEntries,
                            directoryTruncated = directoryTruncated,
                            selectedPath = selectedPath,
                            text = text,
                            loading = loading,
                            mode = mode,
                            rendered = rendered,
                            onSelect = onSelect,
                            onOpenDirectory = onOpenDirectory,
                        )
                    } else {
                        WideProjectBody(
                            changes = changes,
                            directoryPath = directoryPath,
                            directoryEntries = directoryEntries,
                            directoryTruncated = directoryTruncated,
                            selectedPath = selectedPath,
                            text = text,
                            loading = loading,
                            mode = mode,
                            rendered = rendered,
                            onSelect = onSelect,
                            onOpenDirectory = onOpenDirectory,
                            onOpenParentDirectory = onOpenParentDirectory,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun CompactProjectHeader(
    mode: String,
    activeFilePath: String,
    fileFormat: ProjectFileFormat,
    rendered: Boolean,
    loading: Boolean,
    showPathBar: Boolean,
    onBack: () -> Unit,
    onShowFiles: () -> Unit,
    onShowChanges: () -> Unit,
    onShowDiff: () -> Unit,
    onToggleRendered: () -> Unit,
    onTogglePathBar: () -> Unit,
    onCopy: (() -> Unit)?,
    onShare: (() -> Unit)?,
    onRefresh: (() -> Unit)?,
) {
    var menuOpen by remember { mutableStateOf(false) }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 6.dp, vertical = 4.dp)
            .heightIn(min = 44.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        HeaderIconButton(
            label = stringResource(R.string.common_back),
            icon = Icons.Rounded.ChevronLeft,
            tint = MobileDesign.Ink,
            onClick = onBack,
        )

        if (mode == "file") {
            val fileName = activeFilePath.substringAfterLast('/').ifEmpty { stringResource(R.string.project_read_file_short) }
            val parentDir = activeFilePath.substringBeforeLast('/', missingDelimiterValue = "")
            Column(Modifier.weight(1f).padding(horizontal = 2.dp)) {
                Text(
                    text = fileName,
                    color = MobileDesign.Ink,
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (parentDir.isNotEmpty()) {
                    Text(
                        text = parentDir,
                        color = MobileDesign.Muted,
                        fontSize = 11.sp,
                        lineHeight = 14.sp,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            if (fileFormat.supportsRenderedView) {
                Text(
                    text = stringResource(if (rendered) R.string.project_view_source else R.string.project_view_rendered),
                    color = MobileDesign.Accent,
                    style = MaterialTheme.typography.labelMedium,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    modifier = Modifier
                        .testTag(if (rendered) "project.view.source" else "project.view.rendered")
                        .clip(CircleShape)
                        .background(MobileDesign.AccentSoft)
                        .clickable(onClick = onToggleRendered)
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                )
            }

            Box {
                HeaderIconButton(
                    label = stringResource(R.string.common_more),
                    icon = Icons.Rounded.MoreVert,
                    tint = MobileDesign.Ink,
                    onClick = { menuOpen = true },
                )
                DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                    if (onCopy != null) {
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.common_copy)) },
                            onClick = { menuOpen = false; onCopy() },
                        )
                    }
                    if (onShare != null) {
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.common_share)) },
                            onClick = { menuOpen = false; onShare() },
                        )
                    }
                    if (onRefresh != null) {
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.common_refresh)) },
                            onClick = { menuOpen = false; onRefresh() },
                        )
                    }
                    DropdownMenuItem(
                        text = { Text(stringResource(R.string.project_open_path)) },
                        onClick = { menuOpen = false; onTogglePathBar() },
                    )
                }
            }
        } else {
            Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(MobileDesign.Soft)
                        .padding(3.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    SegmentedModeTab(stringResource(R.string.project_files), mode == "files", "project.mode.files", onShowFiles)
                    SegmentedModeTab(stringResource(R.string.project_changes_short), mode == "changes", "project.mode.changes", onShowChanges)
                    SegmentedModeTab(stringResource(R.string.project_diff), mode == "diff", "project.mode.diff", onShowDiff)
                }
            }

            HeaderIconButton(
                label = stringResource(R.string.project_open_path),
                icon = if (showPathBar) Icons.Rounded.Close else Icons.Rounded.Search,
                tint = if (showPathBar) MobileDesign.Accent else MobileDesign.Muted,
                onClick = onTogglePathBar,
            )

            if (mode == "diff" && (onCopy != null || onShare != null)) {
                Box {
                    HeaderIconButton(
                        label = stringResource(R.string.common_more),
                        icon = Icons.Rounded.MoreVert,
                        tint = MobileDesign.Ink,
                        onClick = { menuOpen = true },
                    )
                    DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                        if (onCopy != null) {
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.common_copy)) },
                                onClick = { menuOpen = false; onCopy() },
                            )
                        }
                        if (onShare != null) {
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.common_share)) },
                                onClick = { menuOpen = false; onShare() },
                            )
                        }
                        if (onRefresh != null) {
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.common_refresh)) },
                                onClick = { menuOpen = false; onRefresh() },
                            )
                        }
                    }
                }
            } else if (onRefresh != null) {
                HeaderIconButton(
                    label = stringResource(R.string.common_refresh),
                    icon = Icons.Rounded.Refresh,
                    tint = if (loading) MobileDesign.Accent else MobileDesign.Muted,
                    onClick = onRefresh,
                )
            }
        }
    }
}

@Composable
private fun SegmentedModeTab(label: String, selected: Boolean, tag: String, onClick: () -> Unit) {
    Text(
        text = label,
        color = if (selected) MobileDesign.Ink else MobileDesign.Muted,
        style = MaterialTheme.typography.labelMedium,
        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
        maxLines = 1,
        modifier = Modifier
            .testTag(tag)
            .semantics { this.selected = selected }
            .clip(CircleShape)
            .background(if (selected) MobileDesign.Canvas else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 6.dp),
    )
}

@Composable
private fun HeaderIconButton(
    label: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    tint: Color,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier.size(38.dp).clip(CircleShape).clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = label, tint = tint, modifier = Modifier.size(20.dp))
    }
}

@Composable
private fun InlinePathBar(
    inputPath: String,
    onPathChange: (String) -> Unit,
    onSubmit: () -> Unit,
    onClose: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 4.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(MobileDesign.Soft)
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(Modifier.weight(1f)) {
            if (inputPath.isEmpty()) {
                Text(
                    text = stringResource(R.string.project_path_placeholder),
                    color = MobileDesign.Muted,
                    style = MaterialTheme.typography.labelMedium.copy(fontFamily = FontFamily.Monospace),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            BasicTextField(
                value = inputPath,
                onValueChange = onPathChange,
                singleLine = true,
                textStyle = MaterialTheme.typography.labelMedium.copy(
                    color = MobileDesign.Ink,
                    fontFamily = FontFamily.Monospace,
                ),
                cursorBrush = SolidColor(MobileDesign.Accent),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Go),
                keyboardActions = KeyboardActions(onGo = { onSubmit() }),
                modifier = Modifier.fillMaxWidth().testTag("project.path"),
            )
        }
        Text(
            text = stringResource(R.string.project_read_file),
            color = if (inputPath.isNotBlank()) MobileDesign.Accent else MobileDesign.Muted,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier
                .clip(RoundedCornerShape(6.dp))
                .clickable(enabled = inputPath.isNotBlank(), onClick = onSubmit)
                .padding(horizontal = 6.dp, vertical = 4.dp),
        )
        Icon(
            Icons.Rounded.Close,
            contentDescription = stringResource(R.string.common_close),
            tint = MobileDesign.Muted,
            modifier = Modifier
                .size(18.dp)
                .clip(CircleShape)
                .clickable(onClick = onClose),
        )
    }
}

@Composable
private fun ParentNavigationStrip(
    mode: String,
    openedFrom: String,
    directoryPath: String,
    activeFilePath: String,
    fileFormat: ProjectFileFormat,
    truncated: Boolean,
    onNavigateUp: () -> Unit,
    onOpenDirectory: (String) -> Unit,
) {
    val upLabel = when (mode) {
        "file" -> if (openedFrom == "changes") {
            stringResource(R.string.project_changes_short)
        } else {
            val parent = activeFilePath.substringBeforeLast('/', missingDelimiterValue = "")
            if (parent.isEmpty()) stringResource(R.string.project_root) else parent.substringAfterLast('/')
        }
        "diff" -> stringResource(R.string.project_changes_short)
        else -> stringResource(R.string.project_go_up)
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(MobileDesign.Soft.copy(alpha = 0.45f))
            .padding(horizontal = 12.dp, vertical = 2.dp)
            .heightIn(min = 34.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier
                .testTag("project.dir.parent")
                .clip(RoundedCornerShape(6.dp))
                .clickable(onClick = onNavigateUp)
                .padding(horizontal = 4.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Icon(
                Icons.Rounded.ArrowUpward,
                contentDescription = stringResource(R.string.project_go_up),
                tint = MobileDesign.Accent,
                modifier = Modifier.size(14.dp),
            )
            Text(
                text = upLabel,
                color = MobileDesign.Accent,
                style = MaterialTheme.typography.labelMedium,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }

        if (mode == "files") {
            Box(Modifier.width(1.dp).height(14.dp).background(MobileDesign.Line))
            CompactBreadcrumbs(
                directoryPath = directoryPath,
                onOpenDirectory = onOpenDirectory,
                modifier = Modifier.weight(1f),
            )
        } else {
            Spacer(Modifier.weight(1f))
            if (truncated) {
                Text(
                    text = stringResource(R.string.project_truncated),
                    color = MobileDesign.Muted,
                    fontSize = 11.sp,
                )
            } else if (mode == "file" && fileFormat.badgeLabel != null) {
                Text(
                    text = fileFormat.badgeLabel.orEmpty(),
                    color = MobileDesign.Muted,
                    fontFamily = FontFamily.Monospace,
                    fontSize = 11.sp,
                )
            }
        }
    }
}

@Composable
private fun CompactBreadcrumbs(
    directoryPath: String,
    onOpenDirectory: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val segments = remember(directoryPath) { directoryPath.split('/').filter { it.isNotEmpty() } }
    Row(
        modifier = modifier.horizontalScroll(rememberScrollState()),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text(
            text = stringResource(R.string.project_root),
            color = if (segments.isEmpty()) MobileDesign.Ink else MobileDesign.Muted,
            style = MaterialTheme.typography.labelSmall,
            fontWeight = if (segments.isEmpty()) FontWeight.SemiBold else FontWeight.Normal,
            modifier = Modifier
                .clip(RoundedCornerShape(4.dp))
                .clickable { onOpenDirectory("") }
                .padding(horizontal = 3.dp, vertical = 4.dp),
        )
        segments.forEachIndexed { index, segment ->
            Text("/", color = MobileDesign.Muted.copy(alpha = 0.6f), style = MaterialTheme.typography.labelSmall)
            val target = segments.take(index + 1).joinToString("/")
            val isCurrent = index == segments.lastIndex
            Text(
                text = segment,
                color = if (isCurrent) MobileDesign.Ink else MobileDesign.Muted,
                style = MaterialTheme.typography.labelSmall,
                fontWeight = if (isCurrent) FontWeight.SemiBold else FontWeight.Normal,
                modifier = Modifier
                    .clip(RoundedCornerShape(4.dp))
                    .clickable(enabled = !isCurrent) { onOpenDirectory(target) }
                    .padding(horizontal = 3.dp, vertical = 4.dp),
            )
        }
    }
}

/** Phone portrait: full-bleed directory browser, changes list, or file/diff content. */
@Composable
private fun CompactProjectBody(
    changes: List<ProjectChange>,
    directoryEntries: List<ProjectFileEntry>,
    directoryTruncated: Boolean,
    selectedPath: String?,
    text: ProjectText?,
    loading: Boolean,
    mode: String,
    rendered: Boolean,
    onSelect: (String) -> Unit,
    onOpenDirectory: (String) -> Unit,
) {
    when (mode) {
        "files" -> {
            if (directoryEntries.isEmpty() && !loading) {
                Text(
                    stringResource(R.string.project_empty_files),
                    color = MobileDesign.Muted,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 20.dp),
                )
            } else {
                LazyColumn(Modifier.fillMaxSize()) {
                    if (directoryTruncated) {
                        item {
                            Text(
                                stringResource(R.string.project_truncated),
                                color = MobileDesign.Muted,
                                style = MaterialTheme.typography.labelSmall,
                                modifier = Modifier.padding(horizontal = 14.dp, vertical = 6.dp),
                            )
                        }
                    }
                    items(directoryEntries, key = { it.path }) { entry ->
                        FileEntryRow(
                            entry = entry,
                            selected = entry.path == selectedPath,
                            onClick = {
                                if (entry.isDirectory) onOpenDirectory(entry.path) else onSelect(entry.path)
                            },
                        )
                        HorizontalDivider(
                            thickness = 0.5.dp,
                            color = MobileDesign.Line.copy(alpha = 0.6f),
                            modifier = Modifier.padding(start = 42.dp),
                        )
                    }
                }
            }
        }
        "changes" -> {
            if (changes.isEmpty() && !loading) {
                Text(
                    stringResource(R.string.project_empty),
                    color = MobileDesign.Muted,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 20.dp),
                )
            } else {
                LazyColumn(Modifier.fillMaxSize()) {
                    items(changes) { change ->
                        ChangeRow(
                            change = change,
                            selected = change.path == selectedPath,
                            onClick = { onSelect(change.path) },
                        )
                        HorizontalDivider(
                            thickness = 0.5.dp,
                            color = MobileDesign.Line.copy(alpha = 0.6f),
                            modifier = Modifier.padding(start = 44.dp),
                        )
                    }
                }
            }
        }
        else -> {
            FileOrDiffContent(
                text = text,
                loading = loading,
                isDiff = mode == "diff",
                rendered = rendered,
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

/** Foldable and tablet: directory or changed-file list on the left, full-bleed content on the right. */
@Composable
private fun WideProjectBody(
    changes: List<ProjectChange>,
    directoryPath: String,
    directoryEntries: List<ProjectFileEntry>,
    directoryTruncated: Boolean,
    selectedPath: String?,
    text: ProjectText?,
    loading: Boolean,
    mode: String,
    rendered: Boolean,
    onSelect: (String) -> Unit,
    onOpenDirectory: (String) -> Unit,
    onOpenParentDirectory: () -> Unit,
) {
    Row(Modifier.fillMaxSize()) {
        Column(Modifier.width(LIST_WIDTH_DP.dp).fillMaxHeight()) {
            if (mode == "files" || (mode == "file" && directoryEntries.isNotEmpty())) {
                if (directoryPath.isNotEmpty()) {
                    ParentNavigationStrip(
                        mode = "files",
                        openedFrom = "files",
                        directoryPath = directoryPath,
                        activeFilePath = "",
                        fileFormat = ProjectFileFormat.Plain,
                        truncated = false,
                        onNavigateUp = onOpenParentDirectory,
                        onOpenDirectory = onOpenDirectory,
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = MobileDesign.Line)
                }
                LazyColumn(Modifier.weight(1f).fillMaxWidth()) {
                    if (directoryTruncated) {
                        item {
                            Text(
                                stringResource(R.string.project_truncated),
                                color = MobileDesign.Muted,
                                style = MaterialTheme.typography.labelSmall,
                                modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                            )
                        }
                    }
                    if (directoryEntries.isEmpty() && !loading) {
                        item {
                            Text(
                                stringResource(R.string.project_empty_files),
                                color = MobileDesign.Muted,
                                style = MaterialTheme.typography.bodyMedium,
                                modifier = Modifier.padding(horizontal = 12.dp, vertical = 12.dp),
                            )
                        }
                    } else {
                        items(directoryEntries, key = { it.path }) { entry ->
                            FileEntryRow(
                                entry = entry,
                                selected = entry.path == selectedPath,
                                onClick = {
                                    if (entry.isDirectory) onOpenDirectory(entry.path) else onSelect(entry.path)
                                },
                            )
                        }
                    }
                }
            } else {
                LazyColumn(Modifier.weight(1f).fillMaxWidth()) {
                    if (changes.isEmpty() && !loading) {
                        item {
                            Text(
                                stringResource(R.string.project_empty),
                                color = MobileDesign.Muted,
                                style = MaterialTheme.typography.bodyMedium,
                                modifier = Modifier.padding(horizontal = 12.dp, vertical = 12.dp),
                            )
                        }
                    } else {
                        items(changes) { change ->
                            ChangeRow(
                                change = change,
                                selected = change.path == selectedPath,
                                onClick = { onSelect(change.path) },
                            )
                        }
                    }
                }
            }
        }
        Box(Modifier.width(1.dp).fillMaxHeight().background(MobileDesign.Line))
        FileOrDiffContent(
            text = text,
            loading = loading,
            isDiff = mode == "diff",
            rendered = rendered,
            modifier = Modifier.weight(1f).fillMaxHeight(),
        )
    }
}

@Composable
private fun FileOrDiffContent(
    text: ProjectText?,
    loading: Boolean,
    isDiff: Boolean,
    rendered: Boolean,
    modifier: Modifier = Modifier,
) {
    when {
        loading && text == null -> Box(modifier, contentAlignment = Alignment.Center) {
            WorkingIndicator()
        }
        text == null -> Box(modifier)
        text.text.isEmpty() -> Text(
            stringResource(R.string.project_no_content),
            color = MobileDesign.Muted,
            style = MaterialTheme.typography.bodyMedium,
            modifier = modifier.padding(horizontal = 14.dp, vertical = 20.dp),
        )
        else -> {
            val format = remember(text.path, isDiff) {
                if (isDiff) ProjectFileFormat.Plain else ProjectFileFormat.detectPath(text.path)
            }
            if (rendered && format == ProjectFileFormat.Markdown) {
                Column(
                    modifier = modifier
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 14.dp, vertical = 12.dp)
                        .testTag("project.markdown"),
                ) {
                    MarkdownText(text = text.text, selectable = true)
                    if (text.truncated) {
                        Text(
                            stringResource(R.string.project_truncated),
                            color = MobileDesign.Muted,
                            style = MaterialTheme.typography.labelSmall,
                            modifier = Modifier.padding(top = 10.dp),
                        )
                    }
                }
            } else {
                val dark = isSystemInDarkTheme()
                val lines = remember(text.text, format, rendered, dark) {
                    CodeSyntaxHighlighter.highlightLines(
                        source = text.text,
                        format = format,
                        darkTheme = dark,
                        highlighted = rendered && format.isCodeLanguage,
                    )
                }
                val digits = remember(lines.size) { maxOf(2, maxOf(1, lines.size).toString().length) }
                val gutterWidth = remember(digits) { (digits * 7 + 8).dp }

                SelectionContainer(modifier = modifier.testTag("project.file")) {
                    LazyColumn(Modifier.fillMaxSize()) {
                        if (isDiff && text.truncated) {
                            item {
                                Text(
                                    stringResource(R.string.project_truncated),
                                    color = MobileDesign.Muted,
                                    style = MaterialTheme.typography.labelSmall,
                                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                                )
                            }
                        }
                        itemsIndexed(lines) { index, line ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(IntrinsicSize.Min),
                                verticalAlignment = Alignment.Top,
                            ) {
                                Text(
                                    text = "${index + 1}",
                                    color = MobileDesign.Muted.copy(alpha = 0.8f),
                                    fontFamily = FontFamily.Monospace,
                                    fontSize = 11.sp,
                                    lineHeight = 18.sp,
                                    textAlign = TextAlign.End,
                                    maxLines = 1,
                                    modifier = Modifier
                                        .width(gutterWidth + 14.dp)
                                        .padding(start = 6.dp, end = 8.dp, top = 1.dp, bottom = 1.dp),
                                )
                                Box(
                                    Modifier
                                        .width(0.5.dp)
                                        .fillMaxHeight()
                                        .background(MobileDesign.Line.copy(alpha = 0.7f)),
                                )
                                Text(
                                    text = if (line.isEmpty()) androidx.compose.ui.text.AnnotatedString(" ") else line,
                                    color = MobileDesign.Ink,
                                    fontFamily = FontFamily.Monospace,
                                    fontSize = 12.5.sp,
                                    lineHeight = 18.sp,
                                    softWrap = true,
                                    modifier = Modifier
                                        .weight(1f)
                                        .padding(start = 8.dp, end = 10.dp, top = 1.dp, bottom = 1.dp),
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun FileEntryRow(entry: ProjectFileEntry, selected: Boolean, onClick: () -> Unit) {
    val format = if (entry.isDirectory) ProjectFileFormat.Plain else ProjectFileFormat.detectPath(entry.path)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .testTag("project.entry." + entry.path)
            .heightIn(min = 44.dp)
            .background(if (selected) MobileDesign.AccentSoft else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(
            imageVector = when {
                entry.isDirectory -> Icons.Rounded.Folder
                format.isCodeLanguage -> Icons.Rounded.Code
                else -> Icons.Rounded.Description
            },
            contentDescription = null,
            tint = if (entry.isDirectory || selected) MobileDesign.Accent else MobileDesign.Muted,
            modifier = Modifier.size(18.dp),
        )
        Text(
            text = entry.name,
            color = if (selected) MobileDesign.Accent else MobileDesign.Ink,
            style = MaterialTheme.typography.bodyMedium,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        format.shortTag?.let { tag ->
            Text(
                text = tag,
                color = MobileDesign.Accent,
                fontFamily = FontFamily.Monospace,
                fontSize = 10.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier
                    .clip(RoundedCornerShape(4.dp))
                    .background(MobileDesign.AccentSoft)
                    .padding(horizontal = 5.dp, vertical = 2.dp),
            )
        }
        entry.size?.let { size ->
            Text(
                text = formatBytes(size),
                color = MobileDesign.Muted,
                fontFamily = FontFamily.Monospace,
                fontSize = 11.sp,
            )
        }
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = MobileDesign.Muted.copy(alpha = 0.6f), modifier = Modifier.size(15.dp))
    }
}

@Composable
private fun ChangeRow(change: ProjectChange, selected: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .testTag("project.change." + change.path)
            .heightIn(min = 44.dp)
            .background(if (selected) MobileDesign.AccentSoft else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            text = change.status,
            color = if (selected) MobileDesign.Accent else MobileDesign.Muted,
            fontFamily = FontFamily.Monospace,
            fontSize = 11.sp,
            lineHeight = 13.sp,
            maxLines = 1,
            softWrap = false,
            modifier = Modifier
                .clip(RoundedCornerShape(4.dp))
                .background(MobileDesign.Soft)
                .padding(horizontal = 5.dp, vertical = 2.dp),
        )
        Column(Modifier.weight(1f)) {
            Text(
                text = change.path,
                color = if (selected) MobileDesign.Accent else MobileDesign.Ink,
                style = MaterialTheme.typography.bodyMedium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            change.oldPath?.let { old ->
                Text(
                    text = old + " → " + change.path,
                    color = MobileDesign.Muted,
                    style = MaterialTheme.typography.labelSmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Icon(
            Icons.Rounded.ChevronRight,
            contentDescription = null,
            tint = MobileDesign.Muted.copy(alpha = 0.6f),
            modifier = Modifier.size(15.dp),
        )
    }
}

private fun formatBytes(bytes: Int): String = when {
    bytes < 1024 -> "$bytes B"
    bytes < 1024 * 1024 -> String.format("%.1f KB", bytes / 1024.0)
    else -> String.format("%.1f MB", bytes / (1024.0 * 1024.0))
}
