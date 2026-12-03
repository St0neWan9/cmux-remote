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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.WrapText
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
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
    val predictedText: String = "",
    val pendingBackspaces: Int = 0,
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
    var composingText by remember { mutableStateOf("") }
    var imeFocusTrigger by remember { mutableIntStateOf(0) }
    var scrollToBottomTrigger by remember { mutableIntStateOf(0) }

    val displayedFrame = remember(state.rawFrame, settings.reflowEnabled, viewportColumns) {
        val raw = state.rawFrame ?: return@remember null
        if (!settings.reflowEnabled) raw else reflowEngine.reflow(raw, viewportColumns)
    }

    LaunchedEffect(keyboardMode) {
        if (keyboardMode != TerminalKeyboardMode.NONE) {
            if (headerVisible) onHideHeader()
            scrollToBottomTrigger += 1
        }
        if (keyboardMode != TerminalKeyboardMode.IME) {
            composingText = ""
            softwareKeyboard?.hide()
        }
    }

    fun dispatchPcKey(key: TerminalVirtualKey, extraModifiers: TerminalModifiers = TerminalModifiers()) {
        val activeMods = modifiers.toModifiers()
        val combined = TerminalModifiers(
            shift = activeMods.shift || extraModifiers.shift,
            control = activeMods.control || extraModifiers.control,
            alt = activeMods.alt || extraModifiers.alt,
            meta = activeMods.meta || extraModifiers.meta,
        )
        onSendVirtualKey(key, combined)
        if (!activeMods.isEmpty) {
            modifiers = modifiers.consumeOneShots()
        }
        scrollToBottomTrigger += 1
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
            if (state.allowsInput) {
                TerminalDirectInputBridge(
                    active = keyboardMode == TerminalKeyboardMode.IME && state.allowsInput,
                    focusTrigger = imeFocusTrigger,
                    onCommitText = { text ->
                        val mods = modifiers.toModifiers()
                        onSendCommittedText(text, mods)
                        if (!mods.isEmpty) modifiers = modifiers.consumeOneShots()
                        scrollToBottomTrigger += 1
                    },
                    onVirtualKey = { key, extraMods ->
                        dispatchPcKey(key, extraMods)
                    },
                    onComposingTextChanged = { next ->
                        if (composingText != next) composingText = next
                    },
                )
            }

            TerminalMirrorCanvas(
                frame = displayedFrame,
                fallbackBackground = settings.theme.background,
                fontSizeSp = settings.fontSizeSp,
                reflowMode = settings.reflowEnabled,
                fitToWidth = fitToWidth,
                composingText = composingText,
                predictedText = state.predictedText,
                pendingBackspaces = state.pendingBackspaces,
                scrollToBottomTrigger = scrollToBottomTrigger,
                onViewportColumnsChanged = { cols ->
                    if (cols != viewportColumns) viewportColumns = cols
                },
                onTap = {
                    if (headerVisible) {
                        onHideHeader()
                    } else if (state.allowsInput) {
                        if (keyboardMode == TerminalKeyboardMode.NONE) {
                            keyboardMode = TerminalKeyboardMode.IME
                        } else if (keyboardMode == TerminalKeyboardMode.IME) {
                            imeFocusTrigger += 1
                            scrollToBottomTrigger += 1
                        }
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
                onVirtualKey = { key -> dispatchPcKey(key) },
                onCtrlC = {
                    onSendVirtualKey(TerminalVirtualKey.C, TerminalModifiers(control = true))
                    scrollToBottomTrigger += 1
                },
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
                onKey = { key -> dispatchPcKey(key) },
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

            // Theme, Font Size & Layout Bottom Sheet
            var styleSheetOpen by remember { mutableStateOf(false) }
            DockIconButton(
                icon = Icons.Rounded.Palette,
                contentDescription = stringResource(R.string.mirror_theme),
                palette = palette,
                tag = "mirror.theme",
                onClick = { styleSheetOpen = true },
            )
            if (styleSheetOpen) {
                TerminalStyleSheet(
                    settings = settings,
                    palette = palette,
                    onSettingsChange = onSettingsChange,
                    onDismiss = { styleSheetOpen = false },
                )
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
    onVirtualKey: (TerminalVirtualKey) -> Unit,
    onCtrlC: () -> Unit,
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(palette.imeBarSurface)
            .testTag("mirror.ime_bar"),
    ) {
        HorizontalDivider(thickness = 0.5.dp, color = palette.dividerHairline)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 10.dp, vertical = 6.dp),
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
            ImeQuickChip("←", palette) { onVirtualKey(TerminalVirtualKey.ARROW_LEFT) }
            ImeQuickChip("↓", palette) { onVirtualKey(TerminalVirtualKey.ARROW_DOWN) }
            ImeQuickChip("↑", palette) { onVirtualKey(TerminalVirtualKey.ARROW_UP) }
            ImeQuickChip("→", palette) { onVirtualKey(TerminalVirtualKey.ARROW_RIGHT) }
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
