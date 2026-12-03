package dev.trenta.termremote.terminal

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.WrapText
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.trenta.termremote.R

/**
 * Dedicated modal bottom sheet for terminal mirror styling (font size, mobile reflow vs
 * desktop grid, and 8 curated dark/light theme swatch cards), matching iOS `TerminalStyleSheet`.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TerminalStyleSheet(
    settings: TerminalMirrorSettings,
    palette: TerminalChromePalette,
    onSettingsChange: (TerminalMirrorSettings) -> Unit,
    onDismiss: () -> Unit,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = palette.dockSurface,
        contentColor = palette.primaryInk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp)
                .navigationBarsPadding(),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text(
                text = stringResource(R.string.mirror_theme),
                color = palette.primaryInk,
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
            )

            // Font size selector
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = stringResource(R.string.mirror_font_size_section),
                    color = palette.secondaryInk,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    for (size in TerminalMirrorSettings.fontSizePresets) {
                        val selected = settings.fontSizeSp == size
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .height(38.dp)
                                .clip(RoundedCornerShape(8.dp))
                                .background(if (selected) palette.brandBlue else palette.pillSurface)
                                .clickable { onSettingsChange(settings.copy(fontSizeSp = size)) },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = "$size pt",
                                color = if (selected) Color.White else palette.primaryInk,
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                                fontFamily = FontFamily.Monospace,
                            )
                        }
                    }
                }
            }

            // Layout mode selector
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    StyleLayoutButton(
                        title = stringResource(R.string.mirror_layout_reflow),
                        icon = Icons.AutoMirrored.Rounded.WrapText,
                        selected = settings.reflowEnabled,
                        palette = palette,
                        modifier = Modifier.weight(1f),
                    ) { onSettingsChange(settings.copy(reflowEnabled = true)) }

                    StyleLayoutButton(
                        title = stringResource(R.string.mirror_layout_raw),
                        icon = Icons.Rounded.GridView,
                        selected = !settings.reflowEnabled,
                        palette = palette,
                        modifier = Modifier.weight(1f),
                    ) { onSettingsChange(settings.copy(reflowEnabled = false)) }
                }
            }

            // Dark themes
            ThemeSwatchSection(
                title = stringResource(R.string.mirror_theme_dark_section),
                presets = TerminalTheme.darkPresets,
                selectedId = settings.theme.id,
                palette = palette,
                onPick = { preset ->
                    onSettingsChange(settings.copy(theme = preset))
                    onDismiss()
                },
            )

            // Light themes
            ThemeSwatchSection(
                title = stringResource(R.string.mirror_theme_light_section),
                presets = TerminalTheme.lightPresets,
                selectedId = settings.theme.id,
                palette = palette,
                onPick = { preset ->
                    onSettingsChange(settings.copy(theme = preset))
                    onDismiss()
                },
            )
        }
    }
}

@Composable
private fun StyleLayoutButton(
    title: String,
    icon: ImageVector,
    selected: Boolean,
    palette: TerminalChromePalette,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    Row(
        modifier = modifier
            .height(38.dp)
            .clip(RoundedCornerShape(8.dp))
            .background(if (selected) palette.brandBlue else palette.pillSurface)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = if (selected) Color.White else palette.primaryInk,
            modifier = Modifier.size(15.dp),
        )
        Text(
            text = title,
            color = if (selected) Color.White else palette.primaryInk,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun ThemeSwatchSection(
    title: String,
    presets: List<TerminalTheme>,
    selectedId: String,
    palette: TerminalChromePalette,
    onPick: (TerminalTheme) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            text = title,
            color = palette.secondaryInk,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
        )
        for (rowPresets in presets.chunked(2)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                for (preset in rowPresets) {
                    val selected = preset.id == selectedId
                    val shape = RoundedCornerShape(10.dp)
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .clip(shape)
                            .background(preset.background.toColor())
                            .border(
                                width = if (selected) 2.dp else 1.dp,
                                color = if (selected) palette.brandBlue else palette.keyBorder,
                                shape = shape,
                            )
                            .clickable { onPick(preset) }
                            .padding(11.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            val dots = listOf(1, 2, 3, 4).map { idx ->
                                preset.ansiPalette.getOrElse(idx) { preset.foreground }
                            }
                            for (dot in dots) {
                                Box(
                                    modifier = Modifier
                                        .size(9.dp)
                                        .clip(CircleShape)
                                        .background(dot.toColor()),
                                )
                            }
                            Spacer(Modifier.weight(1f))
                            if (selected) {
                                Icon(
                                    imageVector = Icons.Rounded.CheckCircle,
                                    contentDescription = null,
                                    tint = palette.brandBlue,
                                    modifier = Modifier.size(15.dp),
                                )
                            }
                        }
                        Text(
                            text = preset.displayName,
                            color = preset.foreground.toColor(),
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}
