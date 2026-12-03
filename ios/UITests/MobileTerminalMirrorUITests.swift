import XCTest

/// Verifies the in-conversation `libghostty-vt` terminal mirror toggle, rendering, and UU-Remote-style dual keyboards.
@MainActor
final class MobileTerminalMirrorUITests: XCTestCase {
    func testConversationTerminalMirrorAndDualKeyboards() throws {
        guard let pairingPath = ProcessInfo.processInfo.environment["CMUX_REMOTE_TEST_PAIRING_PATH"], !pairingPath.isEmpty else {
            throw XCTSkip("Supply an isolated fixture pairing file to test the terminal mirror without real sessions.")
        }
        let stateDir = URL(fileURLWithPath: pairingPath).deletingLastPathComponent()
        let observedPath = stateDir.appendingPathComponent("observed-mirror-inputs.json")
        try? FileManager.default.removeItem(at: observedPath)

        let app = XCUIApplication(bundleIdentifier: "dev.trenta.termremote")
        app.launchEnvironment["CMUX_REMOTE_TEST_PAIRING_PATH"] = pairingPath
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)"]
        app.launch()

        // 1. Open the fixture conversation.
        let session = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH %@", "fixture-session")).firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 12), "Fixture session row did not appear.")
        session.tap()

        // 2. Verify the terminal mirror button is directly to the left of the top-right `...` menu button.
        let mirrorToggle = app.buttons["chat.mirror_toggle"]
        let moreButton = app.buttons["chat.more"]
        XCTAssertTrue(mirrorToggle.waitForExistence(timeout: 8), "Mirror toggle button did not appear.")
        XCTAssertTrue(moreButton.waitForExistence(timeout: 5), "More menu button did not appear.")
        XCTAssertLessThan(mirrorToggle.frame.maxX, moreButton.frame.minX + 1,
                          "Mirror toggle must sit to the left of the top-right menu button.")
        XCTAssertLessThan(abs(mirrorToggle.frame.midY - moreButton.frame.midY), 8,
                          "Mirror toggle must align vertically with the top-right menu button.")
        saveScreenshot(app, to: stateDir, name: "01-conversation-header.png")

        // 3. Switch to live terminal mirror mode and verify `libghostty` frame loads (120×28) with dark header.
        mirrorToggle.tap()
        let mirrorContainer = app.otherElements["mirror.container"]
        XCTAssertTrue(mirrorContainer.waitForExistence(timeout: 6), "Terminal mirror container did not appear.")
        let sizeBadge = app.staticTexts["120×28"]
        XCTAssertTrue(sizeBadge.waitForExistence(timeout: 8), "Expected 120×28 libghostty frame dimensions.")
        Thread.sleep(forTimeInterval: 0.4)
        saveScreenshot(app, to: stateDir, name: "02-mirror-initial-dark-reflow.png")

        // 4. Open full PC keyboard and inspect layout.
        let pcButton = app.buttons["mirror.keyboard.pc"]
        XCTAssertTrue(pcButton.waitForExistence(timeout: 4), "PC keyboard mode button missing.")
        pcButton.tap()
        let pcKeyboard = app.otherElements["mirror.pc_keyboard"]
        XCTAssertTrue(pcKeyboard.waitForExistence(timeout: 4), "Full PC keyboard did not appear.")
        Thread.sleep(forTimeInterval: 0.3)
        saveScreenshot(app, to: stateDir, name: "03-mirror-pc-keyboard.png")

        // 5. Toggle Fn to reveal F1-F12, press F2, then toggle Fn back.
        let fnButton = app.buttons["mirror.key.fn"]
        XCTAssertTrue(fnButton.exists, "Fn toggle button missing.")
        fnButton.tap()
        let f2Button = app.buttons["F2"]
        XCTAssertTrue(f2Button.waitForExistence(timeout: 3), "F2 key did not appear after tapping Fn.")
        saveScreenshot(app, to: stateDir, name: "04-mirror-pc-fn-row.png")
        f2Button.tap()
        fnButton.tap()

        // 6. Test sticky modifiers (Ctrl+C, Shift+A) and Arrow Up on the full PC keyboard.
        app.buttons["mirror.key.ctrl"].tap()
        app.buttons["c"].tap()
        app.buttons["mirror.key.shift"].tap()
        app.buttons["A"].tap()
        app.buttons["向上方向键"].tap()
        Thread.sleep(forTimeInterval: 0.8)
        saveScreenshot(app, to: stateDir, name: "05-mirror-after-pc-keys.png")

        // 7. Verify the Bridge fixture received the exact encoded VT sequences from libghostty.
        let observedData = try Data(contentsOf: observedPath)
        let received = try JSONDecoder().decode([String].self, from: observedData)
        XCTAssertTrue(received.contains("\u{03}"), "Expected Ctrl+C (0x03) in received inputs: \(received)")
        XCTAssertTrue(received.contains("A"), "Expected Shift+A ('A') in received inputs: \(received)")
        XCTAssertTrue(received.contains("\u{1b}[A"), "Expected Up arrow (ESC[A) in received inputs: \(received)")
        XCTAssertTrue(received.contains("\u{1b}OQ") || received.contains("\u{1b}[12~"),
                      "Expected F2 VT sequence in received inputs: \(received)")

        // 8. Switch to native iOS IME mode and verify direct terminal typing (no separate native input box).
        let imeButton = app.buttons["mirror.keyboard.ime"]
        XCTAssertTrue(imeButton.exists, "IME mode button missing.")
        imeButton.tap()
        XCTAssertTrue(app.buttons["Ctrl+C"].waitForExistence(timeout: 4), "IME quick shortcut bar did not appear.")
        XCTAssertFalse(app.staticTexts["使用系统输入法输入…"].exists, "Direct terminal input should not show a separate native text box.")
        Thread.sleep(forTimeInterval: 0.5)
        saveScreenshot(app, to: stateDir, name: "06-mirror-ime-keyboard.png")

        // 9. Collapse keyboard, switch to Catppuccin Latte light theme, verify light theme + auto-hidden header reveal.
        let hideButton = app.buttons["mirror.keyboard.hide"]
        if hideButton.exists { hideButton.tap() }
        let themeButton = app.buttons["mirror.theme"]
        XCTAssertTrue(themeButton.waitForExistence(timeout: 3), "Theme menu button missing.")
        themeButton.tap()
        let latteOption = app.buttons["Catppuccin Latte"]
        XCTAssertTrue(latteOption.waitForExistence(timeout: 3), "Catppuccin Latte theme option missing.")
        latteOption.tap()
        Thread.sleep(forTimeInterval: 0.4)
        saveScreenshot(app, to: stateDir, name: "07-mirror-light-theme-reflow.png")

        // Switch back to Ghostty Dark so simulator defaults stay clean, then reveal header and return.
        let revealPill = app.buttons["mirror.header.reveal"]
        XCTAssertTrue(revealPill.waitForExistence(timeout: 4), "Reveal pill missing when header auto-hid.")
        revealPill.tap()
        XCTAssertTrue(mirrorToggle.waitForExistence(timeout: 4), "Header did not reappear after tapping reveal pill.")
        saveScreenshot(app, to: stateDir, name: "08-mirror-light-header-revealed.png")
        mirrorToggle.tap()
        XCTAssertFalse(mirrorContainer.waitForExistence(timeout: 2), "Mirror did not close when toggling back.")
    }

    private func saveScreenshot(_ app: XCUIApplication, to directory: URL, name: String) {
        let shot = app.screenshot()
        try? shot.pngRepresentation.write(to: directory.appendingPathComponent(name))
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
