import XCTest

/// Run on a fresh simulator dedicated to this suite. Use one scenario per installation.
final class Review: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "dev.luma.verba.appletv")
    let remote = XCUIRemote.shared

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launch()
        XCTAssertTrue(app.buttons["搜索视频"].waitForExistence(timeout: 25))
    }

    func testColdPlayback() {
        remote.press(.select)
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        if !field.hasFocus { remote.press(.down) }
        remote.press(.select)
        sleep(1)
        app.typeText("jNQXAC9IVRw\n")
        let result = app.buttons["clip.jNQXAC9IVRw"]
        XCTAssertTrue(result.waitForExistence(timeout: 25))
        if !result.hasFocus { remote.press(.down) }
        XCTAssertTrue(result.hasFocus)
        remote.press(.select)
        let screen = app.buttons["显示播放控制"]
        XCTAssertTrue(screen.waitForExistence(timeout: 8))
        sleep(7)
        XCTAssertTrue(screen.exists)
        remote.press(.menu)
        checkReturn(result)

        remote.press(.select)
        XCTAssertTrue(screen.waitForExistence(timeout: 8))
        sleep(6)
        remote.press(.playPause)
        XCTAssertTrue(app.buttons["播放"].waitForExistence(timeout: 6))
        remote.press(.menu)
        XCTAssertTrue(screen.waitForExistence(timeout: 4))
        remote.press(.select)
        XCTAssertTrue(app.buttons["画质"].waitForExistence(timeout: 4))
        remote.press(.menu)
        XCTAssertTrue(screen.waitForExistence(timeout: 4))
        remote.press(.menu)
        checkReturn(result)

        remote.press(.select, forDuration: 1.2)
        XCTAssertTrue(app.buttons["无痕播放"].waitForExistence(timeout: 6))
        remote.press(.menu)
        checkReturn(result)
    }

    private func checkReturn(_ card: XCUIElement) {
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(card.waitForExistence(timeout: 6))
        XCTAssertTrue(card.hasFocus)
    }

    func testPhonePrompt() {
        for key: XCUIRemote.Button in [.right, .right, .select] {
            remote.press(key)
            usleep(400000)
        }
        XCTAssertTrue(app.buttons["服务商，百炼 · 北京"].waitForExistence(timeout: 8))
        remote.press(.down)
        remote.press(.select)
        let manual = app.buttons["改用遥控器输入"]
        XCTAssertTrue(manual.waitForExistence(timeout: 8))
        XCTAssertTrue(manual.hasFocus)
        remote.press(.menu)
        XCTAssertTrue(app.buttons["服务商，百炼 · 北京"].waitForExistence(timeout: 8))
        remote.press(.menu)
        XCTAssertTrue(app.buttons["guest.studio"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.state, .runningForeground)
    }

    // Local-only opt-in. The authorizing user never needs to scan a test code.
    func testSignIn() {
        sleep(1)
        remote.press(.right)
        XCTAssertTrue(app.buttons["guest.account"].hasFocus)
        for cycle in 0...1 {
            // No movement on the second visit. Select must reopen the same login page.
            remote.press(.select)
            XCTAssertTrue(app.staticTexts["扫码登录 YouTube"].waitForExistence(timeout: 20))
            XCTAssertFalse(app.textFields.firstMatch.exists)
            XCTAssertFalse(app.secureTextFields.firstMatch.exists)
            let codes = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "[A-Za-z0-9]{3,5}(-[A-Za-z0-9]{3,5}){1,2}"))
            XCTAssertEqual(codes.count, 1)
            if cycle == 0 { sleep(7) }
            XCTAssertTrue(app.staticTexts["扫码登录 YouTube"].exists)
            remote.press(.menu)
            XCTAssertTrue(app.buttons["guest.account"].waitForExistence(timeout: 5))
            sleep(1)
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.staticTexts["扫码登录 YouTube"].exists)
        }
    }
}
