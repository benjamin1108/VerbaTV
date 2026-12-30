import XCTest

/// Each run starts with a new simulator, without credentials, past searches or history.
final class Review: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "dev.luma.verba.mobile")

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["搜索"].firstMatch.waitForExistence(timeout: 25))
    }

    func testTouchPlayer() {
        app.buttons["搜索"].firstMatch.tap()
        let search = app.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("jNQXAC9IVRw\n")
        let match = NSPredicate(format: "label CONTAINS[c] %@", "Me at the zoo")
        let result = app.buttons.matching(match).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 25))
        result.tap()
        let slider = app.sliders["播放位置"]
        XCTAssertTrue(slider.waitForExistence(timeout: 20))
        let pause = app.buttons["暂停"]
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()
        XCTAssertTrue(app.buttons["播放"].waitForExistence(timeout: 4))
        let prev = slider.value as? String
        slider.adjust(toNormalizedSliderPosition: 0.6)
        let advanced = NSPredicate(format: "value != %@", prev ?? "")
        let seek = XCTNSPredicateExpectation(predicate: advanced, object: slider)
        XCTAssertEqual(XCTWaiter.wait(for: [seek], timeout: 4), .completed)
        XCTAssertTrue(app.buttons["播放"].exists)
        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(slider.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["播放"].exists)
        let hold = slider.value as? String
        sleep(3)
        XCTAssertEqual(slider.value as? String, hold)
        let frame = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        frame.name = "landscape-paused"
        frame.lifetime = .keepAlways
        add(frame)
        app.buttons["播放"].firstMatch.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 4))
        let timed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", hold ?? ""), object: slider)
        XCTAssertEqual(XCTWaiter.wait(for: [timed], timeout: 3), .completed)
        pause.tap()
        XCTAssertTrue(app.buttons["播放"].waitForExistence(timeout: 4))
        app.buttons["关闭播放器"].firstMatch.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertFalse(slider.exists)
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testTouchChapter() {
        app.buttons["搜索"].firstMatch.tap()
        let search = app.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("jNQXAC9IVRw\n")
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Me at the zoo'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 25))
        result.tap()
        let slider = app.sliders["播放位置"]
        XCTAssertTrue(slider.waitForExistence(timeout: 20))
        let pause = app.buttons["暂停"]
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()
        let play = app.buttons["播放"]
        XCTAssertTrue(play.waitForExistence(timeout: 4))
        let chapters = app.buttons["章节"].firstMatch
        for _ in 0..<3 {
            if chapters.isHittable { break }
            let row = app.scrollViews.containing(.button, identifier: "上一个").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 3))
            row.swipeLeft()
        }
        XCTAssertTrue(chapters.isHittable)
        chapters.tap()
        let choice = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'The cool thing'")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 6))
        choice.tap()
        XCTAssertTrue(app.staticTexts["0:05"].waitForExistence(timeout: 6))
        XCTAssertTrue(play.exists)
        XCTAssertTrue(slider.exists)
        XCTAssertFalse(app.webViews.firstMatch.exists)
        let saved = slider.value as? String
        play.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        let change = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", saved ?? ""), object: slider)
        XCTAssertEqual(XCTWaiter.wait(for: [change], timeout: 3), .completed)
        pause.tap()
        XCTAssertTrue(play.waitForExistence(timeout: 4))
        app.buttons["关闭播放器"].firstMatch.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 6))
    }

    func testStudioAndFilters() {
        app.buttons["AI 双语字幕"].firstMatch.tap()
        let style = app.buttons["字幕样式"].firstMatch
        XCTAssertTrue(style.waitForExistence(timeout: 6))
        style.tap()
        let preview = app.buttons["全屏预览"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        preview.tap()
        XCUIDevice.shared.orientation = .landscapeRight
        let close = app.buttons["关闭"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        close.tap()
        app.buttons["取消"].firstMatch.tap()
        XCUIDevice.shared.orientation = .portrait
        app.buttons["搜索"].firstMatch.tap()
        let filters = app.buttons["筛选"].firstMatch
        XCTAssertTrue(filters.waitForExistence(timeout: 6))
        filters.tap()
        let toggle = app.switches["4K"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let control = toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
        control.withOffset(CGVector(dx: -28, dy: 0)).tap()
        XCTAssertTrue(app.buttons["重置筛选"].firstMatch.isEnabled)
        app.buttons["应用"].firstMatch.tap()
        let reset = app.buttons["重置"].firstMatch
        XCTAssertTrue(reset.waitForExistence(timeout: 4))
        reset.tap()
        XCTAssertFalse(reset.exists)
    }

    /// Only run on the disposable signed-out simulator created by test-mobile.sh.
    /// Stop at Google's own account page. Never fill credentials or authorize a test user.
    func testGoogleSignIn() {
        let welcome = app.buttons["登录账号"].firstMatch
        if welcome.waitForExistence(timeout: 5) {
            welcome.tap()
        } else {
            // The standalone welcome card is replaced by Continue Watching after playback.
            let account = app.buttons["账号"].firstMatch
            XCTAssertTrue(account.waitForExistence(timeout: 10))
            account.tap()
        }
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let safari = XCUIApplication(bundleIdentifier: "com.apple.SafariViewService")
        let dialog = NSPredicate(format: "label CONTAINS[c] 'google.com'")
        let proceed = NSPredicate(format: "label IN %@", ["Continue", "继续"])
        var confirmedGoogle = false
        for _ in 0..<20 {
            let hosts = [springboard, app, safari]
            if let alert = hosts.map({ $0.alerts.firstMatch }).first(where: { $0.exists }) {
                let trusted = alert.staticTexts.matching(dialog).firstMatch.exists
                    || alert.label.lowercased().contains("google.com")
                XCTAssertTrue(trusted)
                confirmedGoogle = trusted
                let button = alert.buttons.matching(proceed).firstMatch
                button.tap()
                if !alert.waitForNonExistence(timeout: 4), alert.staticTexts.matching(dialog).firstMatch.exists {
                    button.tap()
                }
                XCTAssertTrue(alert.waitForNonExistence(timeout: 8))
                break
            }
            if safari.webViews.firstMatch.exists || app.webViews.firstMatch.exists { break }
            usleep(250000)
        }
        XCTAssertFalse(app.staticTexts["此版本尚未启用 Google 登录，请检查更新。"].exists)
        // ASWebAuthenticationSession exposes a nested web view. Use the account
        // input itself, not a single provider translation of its accessibility label.
        let input = NSPredicate(format: "label MATCHES[c] %@", ".*(E-?mail or phone|电子邮件|邮箱|手机号码|电话号码).*")
        let client = NSPredicate(format: "label CONTAINS[c] 'Verba TV'")
        let accountHost = NSPredicate(format: "label CONTAINS[c] 'accounts.google.com' OR value CONTAINS[c] 'accounts.google.com'")
        let next = NSPredicate(format: "label IN %@", ["Next", "下一步"])
        let deadline = Date().addingTimeInterval(35)
        while Date() < deadline {
            for host in [safari, app] {
                let elements = host.webViews.descendants(matching: .any)
                guard elements.matching(client).firstMatch.exists else { continue }
                let domain = host.descendants(matching: .any).matching(accountHost).firstMatch.exists
                let account = host.webViews.textFields.matching(input).firstMatch
                let nextButton = elements.matching(next).firstMatch
                guard (domain || confirmedGoogle), account.exists, nextButton.exists else { continue }
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "google-account-entry"
                shot.lifetime = .keepAlways
                add(shot)
                return
            }
            usleep(400000)
        }
        XCTFail("Google did not present the Verba TV account entry page")
    }
}
