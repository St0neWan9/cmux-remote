package dev.trenta.termremote.ui

import android.graphics.Bitmap
import androidx.activity.ComponentActivity
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import java.io.FileOutputStream
import dev.trenta.termremote.ConversationUi
import dev.trenta.termremote.data.ChatMessage
import dev.trenta.termremote.data.SessionDescriptor
import dev.trenta.termremote.terminal.TerminalMirrorSettings
import dev.trenta.termremote.terminal.TerminalMirrorState
import dev.trenta.termremote.terminal.TerminalModifiers
import dev.trenta.termremote.terminal.TerminalTheme
import dev.trenta.termremote.terminal.TerminalVirtualKey
import dev.trenta.termremote.terminal.TerminalVtEngine
import dev.trenta.termremote.ui.theme.TermRemoteTheme
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.nio.charset.StandardCharsets

/** Exercises the Android conversation terminal mirror UI, dual keyboards, theme switching, and reflow. */
class TerminalMirrorUiTest {
    @get:Rule
    val rule = createAndroidComposeRule<ComponentActivity>()

    @Test
    fun mirrorToggleDualKeyboardsThemeAndReflow() {
        val sentPayloads = mutableListOf<String>()
        val engine = TerminalVtEngine(columns = 120, rows = 28, theme = TerminalTheme.ghosttyDark)

        fun buildFixtureVt(keys: List<String>): ByteArray {
            val ruleLine = "\u001b[38;2;75;82;99m" + "─".repeat(120) + "\u001b[0m"
            val boxTop = "\u001b[38;2;139;180;255m╭" + "─".repeat(118) + "╮\u001b[0m"
            val boxBody = "\u001b[38;2;139;180;255m│\u001b[0m \u001b[1;38;2;139;180;255m❯\u001b[0m \u001b[38;2;232;234;237mClaude Code 风格圆角输入框在 Android 端自动重排\u001b[0m" +
                " ".repeat(68) + "\u001b[38;2;139;180;255m│\u001b[0m"
            val boxBottom = "\u001b[38;2;139;180;255m╰" + "─".repeat(118) + "╯\u001b[0m"
            val statusBar = "\u001b[2m? for shortcuts\u001b[0m" + " ".repeat(72) +
                "\u001b[38;2;245;166;35mauto\u001b[0m · \u001b[38;2;232;234;237mGemini 4 Neon · high\u001b[0m"
            val keyLines = if (keys.isEmpty()) {
                listOf("  \u001b[2m(等待 Android 端输入按键或中文…)\u001b[0m")
            } else {
                keys.mapIndexed { idx, label -> "  \u001b[38;2;158;206;106m[${idx + 1}]\u001b[0m \u001b[1m$label\u001b[0m" }
            }
            val lines = listOf(
                "  \u001b[1;38;2;139;180;255mAntigravity TUI\u001b[0m  \u001b[2m~/projects/cmux-remote\u001b[0m   \u001b[38;2;115;218;202m● Android VT\u001b[0m",
                ruleLine,
                "\u001b[1;38;2;139;180;255m> 测试移动端 TUI 自适应重排、主题切换与双键盘交互（桌面原始宽度 120 列）\u001b[0m",
                "",
                "\u001b[38;2;245;166;35m● Ran\u001b[0m ./gradlew testDebugUnitTest",
                "  \u001b[38;2;115;218;202m✓ 4 tests passed\u001b[0m \u001b[2m(colors · CJK wide chars · cursor · mobile reflow)\u001b[0m",
                "",
                "  \u001b[1m状态面板：\u001b[0m \u001b[48;2;37;68;116m\u001b[38;2;232;234;237m 终端模式 VT \u001b[0m  \u001b[48;2;33;96;61m\u001b[38;2;232;234;237m 实时镜像 \u001b[0m",
                "",
                boxTop,
                boxBody,
                boxBottom,
                "",
                "  \u001b[38;2;245;166;35m最近收到的按键序列：\u001b[0m",
            ) + keyLines + listOf(
                "",
                ruleLine,
                "\u001b[38;2;139;180;255m>\u001b[0m \u001b[38;2;200;205;215mAuto mode: edits & safe commands auto-approved (shift+tab to cycle)\u001b[0m",
                ruleLine,
                statusBar,
            )
            return ("\u001b[2J\u001b[H" + lines.joinToString("\r\n") + "\u001b[17;3H").toByteArray(StandardCharsets.UTF_8)
        }

        fun render(theme: TerminalTheme, keys: List<String>) = run {
            engine.setTheme(theme)
            engine.reset(120, 28)
            engine.feed(buildFixtureVt(keys))
            engine.snapshot()
        }

        val session = SessionDescriptor(
            id = "session-1",
            agent = "claude",
            title = "Fix the sidebar hit area",
            cwd = "/Users/valuz/projects/cmux-remote",
            workspaceID = "ws-1",
            surfaceID = "term-1",
            state = "idle",
            updatedAt = null,
            resumable = false,
        )
        val conversation = ConversationUi(
            session = session,
            messages = listOf(
                ChatMessage(id = "m1", seq = 1, role = "user", kind = "message", text = "当前目录是啥"),
                ChatMessage(id = "m2", seq = 2, role = "assistant", kind = "message", text = "/Users/valuz/projects/cmux-remote"),
            ),
            loading = false,
        )

        rule.setContent {
            TermRemoteTheme {
                var mirrorOpen by remember { mutableStateOf(false) }
                var settings by remember { mutableStateOf(TerminalMirrorSettings()) }
                var keys by remember { mutableStateOf<List<String>>(emptyList()) }
                val frame = remember(settings.theme, keys) { render(settings.theme, keys) }

                ConversationScreen(
                    state = conversation,
                    onBack = {},
                    onDraft = {},
                    onSend = {},
                    onStop = {},
                    hostName = "Mac Studio",
                    canMirrorTerminal = true,
                    mirrorOpen = mirrorOpen,
                    mirrorState = TerminalMirrorState(rawFrame = frame, loading = false, allowsInput = true),
                    mirrorSettings = settings,
                    onToggleMirror = { mirrorOpen = !mirrorOpen },
                    onMirrorSettingsChange = { settings = it },
                    onMirrorVirtualKey = { key, mods ->
                        val payload = engine.encodeKey(key, mods)
                        sentPayloads.add(payload)
                        val label = buildString {
                            if (mods.control) append("CTRL+")
                            if (mods.alt) append("ALT+")
                            if (mods.shift) append("SHIFT+")
                            append(key.name)
                        }
                        keys = keys + label
                    },
                    onMirrorCommittedText = { text, _ ->
                        sentPayloads.add(text)
                        keys = keys + "TEXT($text)"
                    },
                )
            }
        }

        fun snap(name: String) {
            rule.waitForIdle()
            val inst = InstrumentationRegistry.getInstrumentation()
            val bmp = inst.uiAutomation.takeScreenshot() ?: return
            val dir = File(inst.targetContext.getExternalFilesDir(null), "tui-shots").apply { mkdirs() }
            FileOutputStream(File(dir, "$name.png")).use { out ->
                bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
            }
        }

        // 1. Conversation header shows terminal mirror button next to MoreVert
        rule.onNodeWithTag("chat.terminal_mirror").assertIsDisplayed()
        snap("01-android-chat-header")
        rule.onNodeWithTag("chat.terminal_mirror").performClick()
        rule.onNodeWithTag("mirror.container").assertIsDisplayed()
        snap("02-android-mirror-dark-reflow")

        // 2. Open PC Keyboard -> header auto-hides, reveal pill appears
        rule.onNodeWithTag("mirror.keyboard.pc").assertIsDisplayed().performClick()
        rule.onNodeWithTag("mirror.pc_keyboard").assertIsDisplayed()
        rule.onNodeWithTag("mirror.header.reveal").assertIsDisplayed()
        snap("03-android-mirror-pc-keyboard")

        // 3. Toggle Fn -> press F2, then Ctrl+C, then Up arrow
        rule.onNodeWithTag("mirror.pc.fn").performClick()
        rule.onNodeWithTag("mirror.pc.f2").assertIsDisplayed().performClick()
        rule.onNodeWithTag("mirror.pc.ctrl").performClick()
        rule.onNodeWithTag("mirror.pc.c").performClick()
        rule.onNodeWithTag("mirror.pc.up").performClick()
        snap("04-android-mirror-after-keys")

        assertTrue("Expected F2, Ctrl+C, Up payloads", sentPayloads.containsAll(listOf("\u001bOQ", "\u0003", "\u001b[A")))

        // 4. Switch to direct IME mode -> quick-key strip appears with no separate native input box
        rule.onNodeWithTag("mirror.keyboard.ime").performClick()
        rule.onNodeWithTag("mirror.ime_bar").assertIsDisplayed()
        rule.onNodeWithTag("mirror.ime.input").assertDoesNotExist()
        snap("04b-android-mirror-direct-ime")

        // 5. Switch to Paper Light theme via Theme menu
        rule.onNodeWithTag("mirror.keyboard.hide").performClick()
        rule.onNodeWithTag("mirror.theme").performClick()
        rule.onNodeWithText("Paper Light").performClick()
        snap("05-android-mirror-light-reflow")

        // 5. Tap reveal pill to show the light-matched header
        rule.onNodeWithTag("mirror.header.reveal").performClick()
        rule.onNodeWithTag("chat.terminal_mirror").assertIsDisplayed()
        snap("06-android-mirror-light-header")
    }
}
