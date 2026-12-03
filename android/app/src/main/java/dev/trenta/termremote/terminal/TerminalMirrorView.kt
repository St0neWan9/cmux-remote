package dev.trenta.termremote.terminal

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardReturn
import androidx.compose.material.icons.automirrored.rounded.WrapText
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ContentPaste
import androidx.compose.material.icons.rounded.GridView
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.KeyboardHide
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Palette
import androidx.compose.material.icons.rounded.TextFields
import androidx.compose.material.icons.rounded.WarningAmber
import androidx.compose.material.icons.rounded.ZoomIn
import androidx.compose.material.icons.rounded.ZoomOut
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.trenta.termremote.R

/** Which input deck is active under the conversation terminal mirror. */
enum class TerminalKeyboardMode {
    NONE,
    IME,
    PC_FULL,
}

/** Snapshot state rendered by [ConversationTerminalMirrorView]. */
data class TerminalMirrorState(
    val rawFrame: TerminalFrame? = null,
    val loading: Boolean = true,
    val sending: Boolean = false,
    val error: String? = null,
    val allowsInput: Boolean = true,
)

/**
 * Full in-conversation terminal mirror with selectable dark/light themes, mobile TUI reflow,
 * readable font sizing, and UU-Remote-style dual keyboards (Android IME + full PC virtual keyboard).
 */
@Composable
fun ConversationTerminalMirrorView(
    state: TerminalMirrorState,
    settings: TerminalMirrorSettings,
    headerVisible: Boolean,
    onSettingsChange: (TerminalMirrorSettings) -> Unit,
    onSendVirtualKey: (TerminalVirtualKey, TerminalModifiers) -> Unit,
    onSendCommittedText: (String, TerminalModifiers) -> Unit,
    onPasteText: (String) -> Unit,
    onRefresh: () -> Unit,
    onHideHeader: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val palette = remember(settings.theme) { TerminalChromePalette(settings.theme) }
    val reflowEngine = remember { TerminalMobileReflow() }
    val clipboard = LocalClipboardManager.current
    val softwareKeyboard = LocalSoftwareKeyboardController.current

    var keyboardMode by remember { mutableStateOf(TerminalKeyboardMode.NONE) }
    var modifiers by remember { mutableStateOf(TerminalModifierLatch()) }
    var fitToWidth by remember { mutableStateOf(true) }
    var viewportColumns by remember { mutableIntStateOf(44) }

    val displayedFrame = remember(state.rawFrame, settings.reflowEnabled, viewportColumns) {
        val raw = state.rawFrame ?: return@remember null
        if (!settings.reflowEnabled) raw else reflowEngine.reflow(raw, viewportColumns)
    }

    LaunchedEffect(keyboardMode) {
        if (keyboardMode != TerminalKeyboardMode.NONE && headerVisible) {
            onHideHeader()
        }
        if (keyboardMode != TerminalKeyboardMode.IME) {
            softwareKeyboard?.hide()
        }
    }

    fun dispatchPcKey(key: TerminalVirtualKey) {
        val activeMods = modifiers.toModifiers()
        onSendVirtualKey(key, activeMods)
        if (!activeMods.isEmpty) {
            modifiers = modifiers.consumeOneShots()
        }
    }

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(palette.terminalSurface)
            .imePadding()
            .testTag("mirror.container"),
    ) {
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
        ) {
            TerminalMirrorCanvas(
                frame = displayedFrame,
                fallbackBackground = settings.theme.background,
                fontSizeSp = settings.fontSizeSp,
                reflowMode = settings.reflowEnabled,
                fitToWidth = fitToWidth,
                onViewportColumnsChanged = { cols ->
                    if (cols != viewportColumns) viewportColumns = cols
                },
                onTap = {
                    if (headerVisible) {
                        onHideHeader()
                    } else if (keyboardMode == TerminalKeyboardMode.NONE && state.allowsInput) {
                        keyboardMode = TerminalKeyboardMode.IME
                    }
                },
                onDoubleTap = { fitToWidth = !fitToWidth },
            )

            if (state.loading && state.rawFrame == null) {
                Row(
                    modifier = Modifier
                        .align(Alignment.Center)
                        .clip(RoundedCornerShape(12.dp))
                        .background(palette.dockSurface.copy(alpha = 0.94f))
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(16.dp),
                        strokeWidth = 2.dp,
                        color = palette.accentInk,
                    )
                    Text(
                        text = stringResource(R.string.mirror_loading),
                        color = palette.primaryInk,
                        fontSize = 13.sp,
                    )
                }
            }
        }

        if (state.error != null) {
            MirrorErrorBanner(
                message = state.error,
                palette = palette,
                onRefresh = onRefresh,
            )
        }

        MirrorControlDock(
            allowsInput = state.allowsInput,
            keyboardMode = keyboardMode,
            rawFrame = state.rawFrame,
            sending = state.sending,
            settings = settings,
            fitToWidth = fitToWidth,
            palette = palette,
            onToggleIme = {
                keyboardMode = if (keyboardMode == TerminalKeyboardMode.IME) {
                    TerminalKeyboardMode.NONE
                } else {
                    TerminalKeyboardMode.IME
                }
            },
            onTogglePc = {
                keyboardMode = if (keyboardMode == TerminalKeyboardMode.PC_FULL) {
                    TerminalKeyboardMode.NONE
                } else {
                    TerminalKeyboardMode.PC_FULL
                }
            },
            onSettingsChange = onSettingsChange,
            onPaste = {
                val clip = clipboard.getText()?.text
                if (!clip.isNullOrEmpty()) onPasteText(clip)
            },
            onToggleZoom = { fitToWidth = !fitToWidth },
            onHideKeyboard = {
                keyboardMode = TerminalKeyboardMode.NONE
                modifiers = TerminalModifierLatch()
                softwareKeyboard?.hide()
            },
        )

        AnimatedVisibility(
            visible = keyboardMode == TerminalKeyboardMode.IME && state.allowsInput,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            MirrorImeAccessoryBar(
                palette = palette,
                modifiers = modifiers,
                onModifiersChange = { modifiers = it },
                onCommitText = { text ->
                    val mods = modifiers.toModifiers()
                    onSendCommittedText(text, mods)
                    if (!mods.isEmpty) modifiers = modifiers.consumeOneShots()
                },
                onVirtualKey = ::dispatchPcKey,
                onCtrlC = { onSendVirtualKey(TerminalVirtualKey.C, TerminalModifiers(control = true)) },
            )
        }

        AnimatedVisibility(
            visible = keyboardMode == TerminalKeyboardMode.PC_FULL && state.allowsInput,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            TerminalPcKeyboard(
                modifiers = modifiers,
                onModifiersChange = { modifiers = it },
                palette = palette,
                enabled = state.allowsInput,
                onKey = ::dispatchPcKey,
            )
        }
    }
}

@Composable
private fun MirrorErrorBanner(
    message: String,
    palette: TerminalChromePalette,
    onRefresh: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(Color(0xFFDC2626).copy(alpha = if (palette.isDark) 0.20f else 0.10f))
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(
            Icons.Rounded.WarningAmber,
            contentDescription = null,
            tint = Color(0xFFF59E0B),
            modifier = Modifier.size(16.dp),
        )
        Text(
            text = message,
            color = palette.primaryInk,
            fontSize = 12.sp,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Text(
            text = stringResource(R.string.common_refresh),
            color = palette.accentInk,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier
                .clip(RoundedCornerShape(6.dp))
                .clickable(onClick = onRefresh)
                .padding(horizontal = 6.dp, vertical = 4.dp),
        )
    }
}

@Composable
private fun MirrorControlDock(
    allowsInput: Boolean,
    keyboardMode: TerminalKeyboardMode,
    rawFrame: TerminalFrame?,
    sending: Boolean,
    settings: TerminalMirrorSettings,
    fitToWidth: Boolean,
    palette: TerminalChromePalette,
    onToggleIme: () -> Unit,
    onTogglePc: () -> Unit,
    onSettingsChange: (TerminalMirrorSettings) -> Unit,
    onPaste: () -> Unit,
    onToggleZoom: () -> Unit,
    onHideKeyboard: () -> Unit,
) {
    Column(modifier = Modifier.fillMaxWidth()) {
        HorizontalDivider(thickness = 0.5.dp, color = palette.dividerHairline)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(palette.dockSurface)
                .padding(horizontal = 10.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (allowsInput) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .background(palette.pillSurface)
                        .padding(3.dp),
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    ModePillButton(
                        title = stringResource(R.string.mirror_keyboard_ime),
                        icon = Icons.Rounded.TextFields,
                        active = keyboardMode == TerminalKeyboardMode.IME,
                        palette = palette,
                        tag = "mirror.keyboard.ime",
                        onClick = onToggleIme,
                    )
                    ModePillButton(
                        title = stringResource(R.string.mirror_keyboard_pc),
                        icon = Icons.Rounded.Keyboard,
                        active = keyboardMode == TerminalKeyboardMode.PC_FULL,
                        palette = palette,
                        tag = "mirror.keyboard.pc",
                        onClick = onTogglePc,
                    )
                }
            } else {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(50))
                        .background(palette.pillSurface)
                        .padding(horizontal = 10.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Icon(Icons.Rounded.Lock, contentDescription = null, tint = palette.secondaryInk, modifier = Modifier.size(13.dp))
                    Text(
                        text = stringResource(R.string.mirror_read_only),
                        color = palette.secondaryInk,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                    )
                }
            }

            Spacer(Modifier.weight(1f))

            if (keyboardMode == TerminalKeyboardMode.NONE && rawFrame != null) {
                Text(
                    text = "${rawFrame.columns}×${rawFrame.rows}",
                    color = palette.secondaryInk,
                    fontSize = 11.sp,
                    fontFamily = FontFamily.Monospace,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    softWrap = false,
                )
            }

            if (sending) {
                CircularProgressIndicator(
                    modifier = Modifier.size(14.dp),
                    strokeWidth = 2.dp,
                    color = palette.accentInk,
                )
            }

            // Theme, Font Size & Layout Menu
            Box {
                var menuOpen by remember { mutableStateOf(false) }
                DockIconButton(
                    icon = Icons.Rounded.Palette,
                    contentDescription = stringResource(R.string.mirror_theme),
                    palette = palette,
                    tag = "mirror.theme",
                    onClick = { menuOpen = true },
                )
                DropdownMenu(
                    expanded = menuOpen,
                    onDismissRequest = { menuOpen = false },
                ) {
                    // Font sizes
                    DropdownMenuItem(
                        text = {
                            Text(
                                stringResource(R.string.mirror_font_size_section),
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = Color.Gray,
                            )
                        },
                        enabled = false,
                        onClick = {},
                    )
                    for (size in TerminalMirrorSettings.fontSizePresets) {
                        DropdownMenuItem(
                            text = { Text("$size pt") },
                            trailingIcon = if (settings.fontSizeSp == size) {
                                { Icon(Icons.Rounded.Check, contentDescription = null, modifier = Modifier.size(16.dp)) }
                            } else null,
                            onClick = {
                                menuOpen = false
                                onSettingsChange(settings.copy(fontSizeSp = size))
                            },
                        )
                    }
                    HorizontalDivider()
                    // Dark themes
                    DropdownMenuItem(
                        text = {
                            Text(
                                stringResource(R.string.mirror_theme_dark_section),
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = Color.Gray,
                            )
                        },
                        enabled = false,
                        onClick = {},
                    )
                    for (preset in TerminalTheme.darkPresets) {
                        DropdownMenuItem(
                            text = { Text(preset.displayName) },
                            trailingIcon = if (settings.theme.id == preset.id) {
                                { Icon(Icons.Rounded.Check, contentDescription = null, modifier = Modifier.size(16.dp)) }
                            } else null,
                            onClick = {
                                menuOpen = false
                                onSettingsChange(settings.copy(theme = preset))
                            },
                        )
                    }
                    HorizontalDivider()
                    // Light themes
                    DropdownMenuItem(
                        text = {
                            Text(
                                stringResource(R.string.mirror_theme_light_section),
                                fontSize = 11.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = Color.Gray,
                            )
                        },
                        enabled = false,
                        onClick = {},
                    )
                    for (preset in TerminalTheme.lightPresets) {
                        DropdownMenuItem(
                            text = { Text(preset.displayName) },
                            trailingIcon = if (settings.theme.id == preset.id) {
                                { Icon(Icons.Rounded.Check, contentDescription = null, modifier = Modifier.size(16.dp)) }
                            } else null,
                            onClick = {
                                menuOpen = false
                                onSettingsChange(settings.copy(theme = preset))
                            },
                        )
                    }
                }
            }

            DockIconButton(
                icon = if (settings.reflowEnabled) Icons.AutoMirrored.Rounded.WrapText else Icons.Rounded.GridView,
                contentDescription = stringResource(
                    if (settings.reflowEnabled) R.string.mirror_layout_raw else R.string.mirror_layout_reflow,
                ),
                palette = palette,
                tag = "mirror.layout",
                onClick = { onSettingsChange(settings.copy(reflowEnabled = !settings.reflowEnabled)) },
            )

            if (allowsInput) {
                DockIconButton(
                    icon = Icons.Rounded.ContentPaste,
                    contentDescription = stringResource(R.string.mirror_paste),
                    palette = palette,
                    tag = "mirror.paste",
                    onClick = onPaste,
                )
            }

            if (!settings.reflowEnabled) {
                DockIconButton(
                    icon = if (fitToWidth) Icons.Rounded.ZoomIn else Icons.Rounded.ZoomOut,
                    contentDescription = stringResource(
                        if (fitToWidth) R.string.mirror_zoom_actual else R.string.mirror_zoom_fit,
                    ),
                    palette = palette,
                    tag = "mirror.zoom",
                    onClick = onToggleZoom,
                )
            }

            if (keyboardMode != TerminalKeyboardMode.NONE) {
                DockIconButton(
                    icon = Icons.Rounded.KeyboardHide,
                    contentDescription = stringResource(R.string.mirror_keyboard_hide),
                    palette = palette,
                    tag = "mirror.keyboard.hide",
                    onClick = onHideKeyboard,
                )
            }
        }
    }
}

@Composable
private fun MirrorImeAccessoryBar(
    palette: TerminalChromePalette,
    modifiers: TerminalModifierLatch,
    onModifiersChange: (TerminalModifierLatch) -> Unit,
    onCommitText: (String) -> Unit,
    onVirtualKey: (TerminalVirtualKey) -> Unit,
    onCtrlC: () -> Unit,
) {
    val focusRequester = remember { FocusRequester() }
    val softwareKeyboard = LocalSoftwareKeyboardController.current
    var draft by remember { mutableStateOf("") }

    LaunchedEffect(Unit) {
        focusRequester.requestFocus()
        softwareKeyboard?.show()
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(palette.imeBarSurface)
            .testTag("mirror.ime_bar"),
    ) {
        HorizontalDivider(thickness = 0.5.dp, color = palette.dividerHairline)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 10.dp, vertical = 6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .height(36.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(palette.pillSurface)
                        .padding(horizontal = 10.dp),
                    contentAlignment = Alignment.CenterStart,
                ) {
                    if (draft.isEmpty()) {
                        Text(
                            text = stringResource(R.string.mirror_ime_placeholder),
                            color = palette.secondaryInk.copy(alpha = 0.75f),
                            fontSize = 13.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    BasicTextField(
                        value = draft,
                        onValueChange = { next ->
                            if (next.contains('\n')) {
                                val cleaned = next.replace("\n", "")
                                if (cleaned.isNotEmpty()) onCommitText(cleaned)
                                onVirtualKey(TerminalVirtualKey.ENTER)
                                draft = ""
                            } else {
                                draft = next
                            }
                        },
                        singleLine = true,
                        textStyle = TextStyle(
                            color = palette.primaryInk,
                            fontSize = 14.sp,
                        ),
                        cursorBrush = SolidColor(palette.accentInk),
                        keyboardOptions = KeyboardOptions(
                            keyboardType = KeyboardType.Text,
                            imeAction = ImeAction.Send,
                        ),
                        keyboardActions = KeyboardActions(
                            onSend = {
                                if (draft.isNotEmpty()) {
                                    onCommitText(draft)
                                    draft = ""
                                } else {
                                    onVirtualKey(TerminalVirtualKey.ENTER)
                                }
                            },
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .focusRequester(focusRequester)
                            .testTag("mirror.ime.input"),
                    )
                }

                Box(
                    modifier = Modifier
                        .width(42.dp)
                        .height(36.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(palette.brandBlue)
                        .clickable {
                            if (draft.isNotEmpty()) {
                                onCommitText(draft)
                                draft = ""
                            } else {
                                onVirtualKey(TerminalVirtualKey.ENTER)
                            }
                        }
                        .testTag("mirror.ime.send"),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.AutoMirrored.Rounded.KeyboardReturn,
                        contentDescription = stringResource(R.string.mirror_key_enter),
                        tint = Color.White,
                        modifier = Modifier.size(18.dp),
                    )
                }
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                ImeQuickChip("Esc", palette) { onVirtualKey(TerminalVirtualKey.ESCAPE) }
                ImeQuickChip("Tab", palette) { onVirtualKey(TerminalVirtualKey.TAB) }
                ImeModifierChip("Ctrl", modifiers.control, palette) {
                    onModifiersChange(modifiers.copy(control = modifiers.control.advance()))
                }
                ImeModifierChip("Alt", modifiers.alt, palette) {
                    onModifiersChange(modifiers.copy(alt = modifiers.alt.advance()))
                }
                ImeQuickChip("Ctrl+C", palette) { onCtrlC() }
                ImeQuickChip("⌫", palette) { onVirtualKey(TerminalVirtualKey.BACKSPACE) }
                ImeQuickChip("←", palette) { onVirtualKey(TerminalVirtualKey.ARROW_LEFT) }
                ImeQuickChip("↓", palette) { onVirtualKey(TerminalVirtualKey.ARROW_DOWN) }
                ImeQuickChip("↑", palette) { onVirtualKey(TerminalVirtualKey.ARROW_UP) }
                ImeQuickChip("→", palette) { onVirtualKey(TerminalVirtualKey.ARROW_RIGHT) }
            }
        }
    }
}

@Composable
private fun ModePillButton(
    title: String,
    icon: ImageVector,
    active: Boolean,
    palette: TerminalChromePalette,
    tag: String,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(7.dp))
            .background(if (active) palette.brandBlue else Color.Transparent)
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 6.dp)
            .testTag(tag),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = if (active) Color.White else palette.primaryInk.copy(alpha = 0.84f),
            modifier = Modifier.size(14.dp),
        )
        Text(
            text = title,
            color = if (active) Color.White else palette.primaryInk.copy(alpha = 0.84f),
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            softWrap = false,
        )
    }
}

@Composable
private fun DockIconButton(
    icon: ImageVector,
    contentDescription: String,
    palette: TerminalChromePalette,
    tag: String,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .size(34.dp)
            .clip(RoundedCornerShape(8.dp))
            .background(palette.pillSurface)
            .clickable(onClick = onClick)
            .testTag(tag),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = contentDescription,
            tint = palette.primaryInk,
            modifier = Modifier.size(17.dp),
        )
    }
}

@Composable
private fun ImeQuickChip(
    label: String,
    palette: TerminalChromePalette,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .height(30.dp)
            .clip(RoundedCornerShape(6.dp))
            .background(palette.pillSurface)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = palette.primaryInk,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            softWrap = false,
        )
    }
}

@Composable
private fun ImeModifierChip(
    label: String,
    state: StickyModifierState,
    palette: TerminalChromePalette,
    onClick: () -> Unit,
) {
    val bg = when (state) {
        StickyModifierState.LOCKED -> palette.brandBlue
        StickyModifierState.ONE_SHOT -> palette.softBlue
        StickyModifierState.OFF -> palette.pillSurface
    }
    val fg = when (state) {
        StickyModifierState.LOCKED -> Color.White
        StickyModifierState.ONE_SHOT -> palette.accentInk
        StickyModifierState.OFF -> palette.primaryInk
    }
    val shape = RoundedCornerShape(6.dp)
    Box(
        modifier = Modifier
            .height(30.dp)
            .clip(shape)
            .background(bg)
            .border(if (state.isActive) 1.dp else 0.dp, if (state.isActive) palette.accentInk.copy(alpha = 0.65f) else Color.Transparent, shape)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            color = fg,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            maxLines = 1,
            softWrap = false,
        )
    }
}
