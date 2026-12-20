package dev.trenta.termremote.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Code
import androidx.compose.material.icons.rounded.ContentCopy
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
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

/** A conversation's project explorer: browse files, view source/rendered md/py/js/ts, or inspect git changes/diff. */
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
    onOpenDirectory: (String) -> Unit = {},
    onOpenParentDirectory: () -> Unit = {},
    onOpenPath: ((String) -> Unit)? = null,
    onRefresh: (() -> Unit)? = null,
    /** `files`, `changes`, `diff` or `file`; the page keeps the reader's choice on refresh. */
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
    Column(
        modifier
            .fillMaxSize()
            .background(MobileDesign.Canvas)
            .windowInsetsPadding(WindowInsets.safeDrawing),
    ) {
        ProjectHeader(
            title = title,
            onBack = onBack,
            onCopy = text?.let { shown ->
                {
                    clipboard.setText(androidx.compose.ui.text.AnnotatedString(shown.text))
                }
            },
            onShare = text?.let { shown ->
                {
                    val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(android.content.Intent.EXTRA_TEXT, shown.text)
                    }
                    context.startActivity(
                        android.content.Intent.createChooser(send, null)
                            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                    )
                }
            },
            onRefresh = onRefresh,
        )
        if (error != null) {
            Text(
                error,
                color = MaterialTheme.colorScheme.error,
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.fillMaxWidth().padding(horizontal = MobileDesign.PageInset, vertical = 4.dp),
            )
        }
        Row(
            modifier = Modifier.fillMaxWidth().padding(horizontal = MobileDesign.PageInset, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            OutlinedTextField(
                value = inputPath,
                onValueChange = onPathChange,
                modifier = Modifier.weight(1f).testTag("project.path"),
                singleLine = true,
                textStyle = MaterialTheme.typography.labelMedium.copy(fontFamily = FontFamily.Monospace),
                placeholder = { Text(stringResource(R.string.project_path_placeholder), color = MobileDesign.Muted, style = MaterialTheme.typography.labelMedium) },
                shape = RoundedCornerShape(14.dp),
            )
            Text(
                text = stringResource(R.string.project_read_file),
                color = MobileDesign.Accent,
                style = MaterialTheme.typography.labelMedium,
                modifier = Modifier.clip(CircleShape).clickable(onClick = onOpenPathInput).padding(horizontal = 8.dp, vertical = 8.dp),
            )
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = MobileDesign.PageInset, vertical = 2.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ModeChoice(stringResource(R.string.project_files), mode == "files", "project.mode.files", onShowFiles)
            ModeChoice(stringResource(R.string.project_read_file_short), mode == "file", "project.mode.file", onOpenPathInput)
            ModeChoice(stringResource(R.string.project_diff), mode == "diff", "project.mode.diff", onShowDiff)
            ModeChoice(stringResource(R.string.project_changed_files), mode == "changes", "project.mode.changes", onShowChanges)
        }
        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
            val compact = minOf(maxWidth, maxHeight).value < PaneLayoutPolicy.COMPACT_MAX_DP
            val emptyLoading = loading && ((mode == "files" && directoryEntries.isEmpty()) || (mode == "changes" && changes.isEmpty()))
            if (emptyLoading) {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    WorkingIndicator()
                }
            } else if (compact) {
                CompactProjectBody(
                    changes = changes,
                    directoryPath = directoryPath,
                    directoryEntries = directoryEntries,
                    directoryTruncated = directoryTruncated,
                    selectedPath = selectedPath,
                    text = text,
                    loading = loading,
                    mode = mode,
                    onSelect = onSelect,
                    onOpenDirectory = onOpenDirectory,
                    onOpenParentDirectory = onOpenParentDirectory,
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
                    onSelect = onSelect,
                    onOpenDirectory = onOpenDirectory,
                    onOpenParentDirectory = onOpenParentDirectory,
                )
            }
        }
    }
}

@Composable
private fun ProjectHeader(
    title: String,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    onCopy: (() -> Unit)? = null,
    onShare: (() -> Unit)? = null,
    onRefresh: (() -> Unit)? = null,
) {
    WhitePageHeader(
        title = title,
        dismissal = PageDismissal.Back,
        onDismiss = onBack,
        trailing = {
            Row {
                if (onCopy != null) HeaderAction(stringResource(R.string.common_copy), Icons.Rounded.ContentCopy, onCopy)
                if (onShare != null) HeaderAction(stringResource(R.string.common_share), Icons.Rounded.Share, onShare)
                if (onRefresh != null) HeaderAction(stringResource(R.string.common_refresh), Icons.Rounded.Refresh, onRefresh)
            }
        },
    )
}

@Composable
private fun ModeChoice(label: String, selected: Boolean, tag: String, onClick: () -> Unit) {
    Text(
        text = label,
        color = if (selected) MobileDesign.Canvas else MobileDesign.Muted,
        style = MaterialTheme.typography.labelMedium,
        maxLines = 1,
        modifier = Modifier
            .testTag(tag)
            .semantics { this.selected = selected }
            .clip(CircleShape)
            .background(if (selected) MobileDesign.Ink else MobileDesign.Soft)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 8.dp),
    )
}

@Composable
private fun HeaderAction(label: String, icon: androidx.compose.ui.graphics.vector.ImageVector, onClick: () -> Unit) {
    Box(
        modifier = Modifier.size(44.dp).clip(CircleShape).clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = label, tint = MobileDesign.Muted, modifier = Modifier.size(19.dp))
    }
}

/** Phone portrait: file browser or changed paths above the text, in one scrollable column. */
@Composable
private fun CompactProjectBody(
    changes: List<ProjectChange>,
    directoryPath: String,
    directoryEntries: List<ProjectFileEntry>,
    directoryTruncated: Boolean,
    selectedPath: String?,
    text: ProjectText?,
    loading: Boolean,
    mode: String,
    onSelect: (String) -> Unit,
    onOpenDirectory: (String) -> Unit,
    onOpenParentDirectory: () -> Unit,
) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        if (mode == "files") {
            DirectoryBrowserBlock(
                directoryPath = directoryPath,
                entries = directoryEntries,
                truncated = directoryTruncated,
                selectedPath = selectedPath,
                loading = loading,
                onOpenDirectory = onOpenDirectory,
                onOpenParentDirectory = onOpenParentDirectory,
                onSelectFile = onSelect,
            )
        } else if (mode == "changes") {
            if (changes.isEmpty()) {
                if (!loading) {
                    Text(
                        stringResource(R.string.project_empty),
                        color = MobileDesign.Muted,
                        style = MaterialTheme.typography.bodyMedium,
                        modifier = Modifier.fillMaxWidth().padding(horizontal = MobileDesign.PageInset, vertical = 12.dp),
                    )
                }
            } else {
                Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp)) {
                    changes.forEach { change ->
                        ChangeRow(
                            change = change,
                            selected = change.path == selectedPath,
                            onClick = { onSelect(change.path) },
                        )
                    }
                }
            }
        }
        when {
            loading && text == null && (mode == "file" || mode == "diff") -> Box(
                Modifier.fillMaxWidth().padding(vertical = 24.dp),
                contentAlignment = Alignment.Center,
            ) {
                WorkingIndicator()
            }
            text != null && text.text.isEmpty() -> Text(
                stringResource(R.string.project_no_content),
                color = MobileDesign.Muted,
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.padding(horizontal = MobileDesign.PageInset, vertical = 12.dp),
            )
            text != null -> ProjectTextBlock(
                text = text,
                isDiff = mode == "diff",
                modifier = Modifier.fillMaxWidth().padding(horizontal = MobileDesign.PageInset, vertical = 12.dp),
            )
        }
    }
}

/** Foldable and tablet: directory or changed-file list at a fixed width, content filling the rest. */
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
    onSelect: (String) -> Unit,
    onOpenDirectory: (String) -> Unit,
    onOpenParentDirectory: () -> Unit,
) {
    Row(Modifier.fillMaxSize()) {
        LazyColumn(
            modifier = Modifier.width(LIST_WIDTH_DP.dp).fillMaxHeight(),
            contentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            if (mode == "files" || (mode == "file" && directoryEntries.isNotEmpty())) {
                item {
                    DirectoryBreadcrumbs(
                        directoryPath = directoryPath,
                        onOpenDirectory = onOpenDirectory,
                        modifier = Modifier.padding(bottom = 6.dp),
                    )
                }
                if (directoryPath.isNotEmpty()) {
                    item {
                        ParentDirectoryRow(onClick = onOpenParentDirectory)
                    }
                }
                if (directoryEntries.isEmpty() && !loading) {
                    item {
                        Text(
                            stringResource(R.string.project_empty_files),
                            color = MobileDesign.Muted,
                            style = MaterialTheme.typography.bodyMedium,
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 8.dp),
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
            } else if (changes.isEmpty()) {
                if (!loading) {
                    item {
                        Text(
                            stringResource(R.string.project_empty),
                            color = MobileDesign.Muted,
                            style = MaterialTheme.typography.bodyMedium,
                            modifier = Modifier.padding(horizontal = MobileDesign.PageInset, vertical = 8.dp),
                        )
                    }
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
        Box(Modifier.width(1.dp).fillMaxHeight().background(MobileDesign.Line))
        Box(Modifier.weight(1f).fillMaxHeight()) {
            when {
                loading && text == null && (mode == "file" || mode == "diff") -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    WorkingIndicator()
                }
                text != null && text.text.isEmpty() -> Text(
                    stringResource(R.string.project_no_content),
                    color = MobileDesign.Muted,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.padding(horizontal = MobileDesign.PageInset, vertical = 12.dp),
                )
                text != null -> Column(
                    Modifier
                        .fillMaxSize()
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = MobileDesign.PageInset, vertical = 12.dp),
                ) {
                    ProjectTextBlock(text = text, isDiff = mode == "diff")
                }
            }
        }
    }
}

@Composable
private fun DirectoryBrowserBlock(
    directoryPath: String,
    entries: List<ProjectFileEntry>,
    truncated: Boolean,
    selectedPath: String?,
    loading: Boolean,
    onOpenDirectory: (String) -> Unit,
    onOpenParentDirectory: () -> Unit,
    onSelectFile: (String) -> Unit,
) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp)) {
        DirectoryBreadcrumbs(
            directoryPath = directoryPath,
            onOpenDirectory = onOpenDirectory,
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 6.dp),
        )
        if (directoryPath.isNotEmpty()) {
            ParentDirectoryRow(onClick = onOpenParentDirectory)
        }
        if (truncated) {
            Text(
                stringResource(R.string.project_truncated),
                color = MobileDesign.Muted,
                style = MaterialTheme.typography.labelMedium,
                modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
            )
        }
        if (entries.isEmpty() && !loading) {
            Text(
                stringResource(R.string.project_empty_files),
                color = MobileDesign.Muted,
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 12.dp),
            )
        } else {
            entries.forEach { entry ->
                FileEntryRow(
                    entry = entry,
                    selected = entry.path == selectedPath,
                    onClick = {
                        if (entry.isDirectory) onOpenDirectory(entry.path) else onSelectFile(entry.path)
                    },
                )
            }
        }
    }
}

@Composable
private fun DirectoryBreadcrumbs(
    directoryPath: String,
    onOpenDirectory: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val segments = remember(directoryPath) { directoryPath.split('/').filter { it.isNotEmpty() } }
    Row(
        modifier = modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        val rootSelected = segments.isEmpty()
        Text(
            text = stringResource(R.string.project_root),
            color = if (rootSelected) MobileDesign.Accent else MobileDesign.Muted,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = if (rootSelected) FontWeight.SemiBold else FontWeight.Normal,
            modifier = Modifier
                .clip(CircleShape)
                .background(MobileDesign.Soft)
                .clickable { onOpenDirectory("") }
                .padding(horizontal = 10.dp, vertical = 5.dp),
        )
        segments.forEachIndexed { index, segment ->
            Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = MobileDesign.Muted, modifier = Modifier.size(14.dp))
            val target = segments.take(index + 1).joinToString("/")
            val isCurrent = index == segments.lastIndex
            Text(
                text = segment,
                color = if (isCurrent) MobileDesign.Accent else MobileDesign.Muted,
                style = MaterialTheme.typography.labelMedium,
                fontWeight = if (isCurrent) FontWeight.SemiBold else FontWeight.Normal,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(MobileDesign.Soft)
                    .clickable { onOpenDirectory(target) }
                    .padding(horizontal = 10.dp, vertical = 5.dp),
            )
        }
    }
}

@Composable
private fun ParentDirectoryRow(onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .testTag("project.dir.parent")
            .heightIn(min = MobileDesign.Control)
            .clip(RoundedCornerShape(10.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(Icons.Rounded.Folder, contentDescription = null, tint = MobileDesign.Muted, modifier = Modifier.size(18.dp))
        Text("..", color = MobileDesign.Muted, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun FileEntryRow(entry: ProjectFileEntry, selected: Boolean, onClick: () -> Unit) {
    val format = if (entry.isDirectory) ProjectFileFormat.Plain else ProjectFileFormat.detectPath(entry.path)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .testTag("project.entry." + entry.path)
            .heightIn(min = MobileDesign.Control)
            .clip(RoundedCornerShape(10.dp))
            .background(if (selected) MobileDesign.AccentSoft else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 8.dp),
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
                    .clip(RoundedCornerShape(5.dp))
                    .background(MobileDesign.AccentSoft)
                    .padding(horizontal = 6.dp, vertical = 2.dp),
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
        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = MobileDesign.Muted, modifier = Modifier.size(16.dp))
    }
}

@Composable
private fun ChangeRow(change: ProjectChange, selected: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .testTag("project.change." + change.path)
            .heightIn(min = MobileDesign.Control)
            .clip(RoundedCornerShape(10.dp))
            .background(if (selected) MobileDesign.AccentSoft else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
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
                .clip(RoundedCornerShape(5.dp))
                .background(MobileDesign.Code)
                .padding(horizontal = 5.dp, vertical = 3.dp),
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
                    style = MaterialTheme.typography.labelMedium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Icon(
            Icons.Rounded.ChevronRight,
            contentDescription = null,
            tint = MobileDesign.Muted,
            modifier = Modifier.size(16.dp),
        )
    }
}

/** Displays a project file (rendered Markdown, highlighted Python/JS/TS, or raw source with line numbers) or a diff. */
@Composable
private fun ProjectTextBlock(text: ProjectText, isDiff: Boolean = false, modifier: Modifier = Modifier) {
    val format = remember(text.path, isDiff) {
        if (isDiff) ProjectFileFormat.Plain else ProjectFileFormat.detectPath(text.path)
    }
    var rendered by remember(text.path, isDiff) { mutableStateOf(format.supportsRenderedView) }
    val dark = isSystemInDarkTheme()

    Column(modifier) {
        if (!isDiff && format.supportsRenderedView) {
            Row(
                modifier = Modifier.fillMaxWidth().padding(bottom = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                format.badgeLabel?.let { badge ->
                    Text(
                        text = badge,
                        color = MobileDesign.Accent,
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(MobileDesign.AccentSoft)
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                    )
                }
                Spacer(Modifier.weight(1f))
                ModeChoice(stringResource(R.string.project_view_rendered), rendered, "project.view.rendered") { rendered = true }
                ModeChoice(stringResource(R.string.project_view_source), !rendered, "project.view.source") { rendered = false }
            }
        }

        if (rendered && format == ProjectFileFormat.Markdown) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .testTag("project.markdown")
                    .clip(RoundedCornerShape(16.dp))
                    .background(MobileDesign.Soft.copy(alpha = 0.55f))
                    .padding(16.dp),
            ) {
                MarkdownText(text = text.text, selectable = true)
            }
        } else {
            val linesCount = remember(text.text) { maxOf(1, text.text.count { it == '\n' } + 1) }
            val lineNumbers = remember(linesCount) { (1..linesCount).joinToString("\n") }
            val digits = remember(linesCount) { maxOf(2, linesCount.toString().length) }
            val annotated = remember(text.text, format, rendered, dark) {
                if (rendered && format.isCodeLanguage) {
                    CodeSyntaxHighlighter.highlight(text.text, format, dark)
                } else {
                    null
                }
            }
            val horizontal = rememberScrollState()
            LaunchedEffect(text.path) { horizontal.scrollTo(0) }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(MobileDesign.Code)
                    .padding(14.dp),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = lineNumbers,
                    color = MobileDesign.Muted,
                    fontFamily = FontFamily.Monospace,
                    fontSize = 12.sp,
                    lineHeight = 19.sp,
                    textAlign = TextAlign.End,
                    modifier = Modifier.width((digits * 8 + 4).dp),
                )
                SelectionContainer(modifier = Modifier.weight(1f).testTag("project.file")) {
                    if (annotated != null) {
                        Text(
                            text = annotated,
                            color = MobileDesign.Ink,
                            fontFamily = FontFamily.Monospace,
                            fontSize = 13.sp,
                            lineHeight = 19.sp,
                            maxLines = Int.MAX_VALUE,
                            softWrap = true,
                        )
                    } else {
                        Text(
                            text = text.text,
                            color = MobileDesign.Ink,
                            fontFamily = FontFamily.Monospace,
                            fontSize = 13.sp,
                            lineHeight = 19.sp,
                            maxLines = Int.MAX_VALUE,
                            softWrap = true,
                        )
                    }
                }
            }
        }

        if (text.truncated) {
            Text(
                stringResource(R.string.project_truncated),
                color = MobileDesign.Muted,
                style = MaterialTheme.typography.labelMedium,
                modifier = Modifier.padding(top = 8.dp),
            )
        }
    }
}

private fun formatBytes(bytes: Int): String = when {
    bytes < 1024 -> "$bytes B"
    bytes < 1024 * 1024 -> String.format("%.1f KB", bytes / 1024.0)
    else -> String.format("%.1f MB", bytes / (1024.0 * 1024.0))
}
