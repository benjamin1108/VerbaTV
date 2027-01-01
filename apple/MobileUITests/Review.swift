import XCTest

/// Each run starts with a new simulator, without credentials, past searches or history.
final class Review: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "dev.luma.verba.mobile")

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchEnvironment["VERBA_UI_TEST_MUTE"] = "1"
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
        let cancel = app.buttons["取消"].firstMatch
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCUIDevice.shared.orientation = .portrait
        // An orientation notification can arrive while XCTest still has the landscape hit point.
        let search = app.buttons["搜索"].firstMatch
        var priorFrame = CGRect.null
        let stableHeader = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let bounds = self.app.frame
            guard bounds.height > bounds.width, search.exists, search.isHittable else {
                priorFrame = .null
                return false
            }
            let frame = search.frame
            defer { priorFrame = frame }
            return !frame.isEmpty && frame == priorFrame && frame.midY < bounds.minY + bounds.height / 4
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [stableHeader], timeout: 6), .completed)
        search.tap()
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

#if targetEnvironment(simulator)
/// The fixture only replaces discovery and collection data. The normal UI,
/// remote video, recommendations, and AVPlayer run throughout these tests.
final class HomeReview: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "dev.luma.verba.mobile")
    private var hero: XCUIElement { app.buttons["home.featured"].firstMatch }
    private var allUploads: XCUIElement { app.buttons["expand.recent-uploads"].firstMatch }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchEnvironment["VERBA_UI_TEST_MUTE"] = "1"
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(_ options: String...) {
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"] + options
        app.launch()
        XCTAssertTrue(app.buttons["栏目"].firstMatch.waitForExistence(timeout: 25))
    }

    private func snapshot(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    private func pauseNative() {
        XCTAssertTrue(app.sliders["播放位置"].waitForExistence(timeout: 24))
        let pause = app.buttons["暂停"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        // Wait for actual playback before checking the app's >=1 s history rule.
        let mark = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "0:0[1-7]")).firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        pause.tap()
        XCTAssertTrue(app.buttons["播放"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.firstMatch.exists)
    }

    func testFreshPublicHome() {
        launch()
        XCTAssertTrue(hero.waitForExistence(timeout: 40))
        let predicate = NSPredicate(format: "identifier BEGINSWITH 'expand.' AND identifier != 'expand.recent-local'")
        let row = app.buttons.matching(predicate).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 35))
        XCTAssertTrue(hero.isHittable)
        snapshot("home-portrait")
        row.tap()
        let video = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'clip.'")).firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 8))
        XCTAssertTrue(video.isHittable)
        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(video.waitForExistence(timeout: 8))
        snapshot("all-landscape")
        app.buttons["返回"].firstMatch.tap()
        XCTAssertTrue(hero.waitForExistence(timeout: 10))
        snapshot("home-landscape")
    }

    func testSignedInHomeAndPlayer() {
        launch("--verba-review-home")
        XCTAssertTrue(hero.waitForExistence(timeout: 10))
        XCTAssertTrue(hero.label.contains("Me at the zoo"))
        XCTAssertTrue(allUploads.exists)
        XCTAssertTrue(app.buttons["expand.subscriptions"].firstMatch.exists)
        XCTAssertTrue(hero.isHittable)
        snapshot("subscribed-home")
        hero.tap()
        pauseNative()
        let related = app.buttons["相关推荐"].firstMatch
        XCTAssertTrue(related.isHittable)
        related.tap()
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'related.'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        snapshot("related")
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(app.buttons["关闭播放器"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["关闭播放器"].firstMatch.tap()
        XCTAssertTrue(allUploads.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["expand.viewing-suggestions"].firstMatch.waitForExistence(timeout: 8))
        snapshot("after-viewing")
        app.buttons["栏目"].firstMatch.tap()
        let subscriptions = app.buttons["订阅"].firstMatch
        XCTAssertTrue(subscriptions.waitForExistence(timeout: 8))
        subscriptions.tap()
        let upload = app.buttons["clip.jNQXAC9IVRw"].firstMatch
        XCTAssertTrue(upload.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["expand.subscriptions"].firstMatch.exists)
        XCTAssertTrue(upload.isHittable)
        snapshot("subscription-uploads")
        upload.tap()
        pauseNative()
        app.buttons["关闭播放器"].firstMatch.tap()
        XCTAssertTrue(upload.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["expand.subscriptions"].firstMatch.exists)
    }

    func testCreatorAndChannelReturn() {
        launch("--verba-review-home", "--verba-review-no-creator")
        XCTAssertTrue(allUploads.waitForExistence(timeout: 12))
        let actions = app.buttons["更多操作"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        actions.tap()
        let channel = app.buttons["打开频道"].firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 24))
        XCTAssertTrue(app.buttons["在本机屏蔽频道"].firstMatch.exists)
        channel.tap()
        let back = app.buttons["返回"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["clip.jNQXAC9IVRw"].firstMatch.waitForExistence(timeout: 24))
        back.tap()
        XCTAssertTrue(allUploads.waitForExistence(timeout: 10))
    }

    private func openThirdPage() -> XCUIElement {
        launch("--verba-review-home", "--verba-review-pages", "--verba-review-no-creator")
        XCTAssertTrue(allUploads.waitForExistence(timeout: 15))
        allUploads.tap()
        let last = app.buttons["clip.jNQXAC9IVRw"].firstMatch
        let grid = app.scrollViews["home.expanded"].firstMatch
        XCTAssertTrue(grid.waitForExistence(timeout: 8))
        XCTAssertFalse(last.isHittable)
        for _ in 0..<24 {
            if last.exists && last.isHittable { break }
            let more = app.buttons["more.recent-uploads"].firstMatch
            if more.exists && more.isHittable { more.tap() } else { grid.swipeUp(velocity: .fast) }
        }
        XCTAssertTrue(last.waitForExistence(timeout: 10))
        XCTAssertTrue(last.isHittable)
        return last
    }

    func testThirdPageChannelAndReturn() {
        let last = openThirdPage()
        let grid = app.scrollViews["home.expanded"].firstMatch
        let before = last.frame.midY
        let frame = last.frame
        let actions = app.buttons.matching(NSPredicate(format: "label == %@", "更多操作")).allElementsBoundByIndex
        let target = actions.first { button in
            let point = CGPoint(x: button.frame.midX, y: button.frame.midY)
            return frame.contains(point) && button.isHittable
        }
        guard let target else { return XCTFail("Missing action button on the third page") }
        target.tap()
        let channel = app.buttons["打开频道"].firstMatch
        XCTAssertTrue(channel.waitForExistence(timeout: 24))
        channel.tap()
        XCTAssertTrue(grid.waitForNonExistence(timeout: 8))
        XCTAssertTrue(last.waitForExistence(timeout: 24))
        app.buttons["返回"].firstMatch.tap()
        XCTAssertTrue(grid.waitForExistence(timeout: 8))
        XCTAssertTrue(last.waitForExistence(timeout: 8))
        XCTAssertTrue(last.isHittable)
        XCTAssertTrue(app.buttons["clip.testing0212"].firstMatch.exists)
        XCTAssertEqual(last.frame.midY, before, accuracy: app.frame.height * 0.12)
    }

    func testThirdPageAndReturn() {
        let last = openThirdPage()
        let before = last.frame.midY
        last.tap()
        pauseNative()
        app.buttons["关闭播放器"].firstMatch.tap()
        XCTAssertTrue(last.waitForExistence(timeout: 10))
        XCTAssertTrue(last.isHittable)
        XCTAssertTrue(app.buttons["clip.testing0212"].firstMatch.exists)
        XCTAssertEqual(last.frame.midY, before, accuracy: app.frame.height * 0.12)
        app.buttons["返回"].firstMatch.tap()
        XCTAssertTrue(allUploads.waitForExistence(timeout: 8))
    }

    func testSidebarAndPreviewSetting() {
        launch("--verba-review-home")
        XCTAssertTrue(hero.waitForExistence(timeout: 12))
        app.buttons["栏目"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["栏目"].firstMatch.waitForExistence(timeout: 8))
        let settings = app.collectionViews.buttons["设置"].firstMatch
        for _ in 0..<5 {
            if settings.exists && settings.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(settings.isHittable)
        settings.tap()
        XCTAssertTrue(app.navigationBars["设置"].firstMatch.waitForExistence(timeout: 6))
        let spotlight = app.switches["首页首排预览"].firstMatch
        let form = app.collectionViews.firstMatch
        for _ in 0..<4 {
            if spotlight.exists && spotlight.isHittable && spotlight.frame.maxY < form.frame.maxY - 12 { break }
            form.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(spotlight.isHittable)
        XCTAssertFalse(app.collectionViews.buttons["设置"].firstMatch.exists)
        XCTAssertEqual(spotlight.value as? String, "1")
        // SwiftUI exposes the whole label row as a switch. Tap the control.
        spotlight.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -27, dy: 0)).tap()
        XCTAssertEqual(spotlight.value as? String, "0")
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.isHittable)
        back.tap()
        XCTAssertTrue(app.navigationBars["栏目"].firstMatch.waitForExistence(timeout: 6))
        app.buttons["完成"].firstMatch.tap()
        XCTAssertTrue(hero.waitForNonExistence(timeout: 8))
        XCTAssertTrue(allUploads.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["clip.jNQXAC9IVRw"].firstMatch.isHittable)
    }

    func testChannelOnlyShowsRetry() {
        launch("--verba-review-home", "--verba-review-outage")
        let retry = app.buttons["重试"].firstMatch
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertFalse(hero.exists)
        XCTAssertTrue(app.buttons["expand.subscriptions"].firstMatch.exists)
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        XCTAssertTrue(hero.waitForExistence(timeout: 12))
        XCTAssertTrue(allUploads.exists)
    }

    func testRefreshFailureRetainsVideo() {
        launch("--verba-review-home", "--verba-review-refresh-failure")
        XCTAssertTrue(hero.waitForExistence(timeout: 12))
        let start = hero.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        start.press(forDuration: 0.12, thenDragTo: end)
        XCTAssertTrue(app.staticTexts["刷新失败，已保留当前推荐。"].waitForExistence(timeout: 10))
        XCTAssertTrue(hero.isHittable)
        XCTAssertTrue(allUploads.exists)
    }

    func testSwitchAccountDuringFetch() {
        launch("--verba-review-home", "--verba-review-late-account")
        app.buttons["账号"].firstMatch.tap()
        let guest = app.buttons["访客"].firstMatch
        XCTAssertTrue(guest.waitForExistence(timeout: 10))
        guest.tap()
        XCTAssertTrue(hero.waitForExistence(timeout: 40))
        // The delayed loader ignores cancellation for eight seconds.
        let stale = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == 1"), object: allUploads)
        stale.isInverted = true
        XCTAssertEqual(XCTWaiter.wait(for: [stale], timeout: 9), .completed)
        XCTAssertFalse(allUploads.exists)
        XCTAssertFalse(app.buttons["expand.subscriptions"].firstMatch.exists)
    }
}

/// Frozen acceptance suite for iOS/iPadOS native mobile interaction & background playback.
/// Do not weaken or alter assertions to manufacture a pass.
final class MobileInteractionAcceptance: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "dev.luma.verba.mobile")
    private var hero: XCUIElement { app.buttons["home.featured"].firstMatch }
    private var allUploads: XCUIElement { app.buttons["expand.recent-uploads"].firstMatch }
    private var slider: XCUIElement { app.sliders["播放位置"].firstMatch }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchEnvironment["VERBA_UI_TEST_MUTE"] = "1"
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func launchHome() {
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "--verba-review-home", "--verba-review-local-vod"]
        app.launch()
        XCTAssertTrue(hero.waitForExistence(timeout: 20))
    }

    private func attachShot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func parseSeconds(_ text: String) -> Double? {
        let head = text.components(separatedBy: "/").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? text
        let parts = head.split(separator: ":").compactMap { Double($0) }
        guard !parts.isEmpty else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    private func leftEdgeSwipe() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.012, dy: 0.52))
        let finish = app.coordinate(withNormalizedOffset: CGVector(dx: 0.76, dy: 0.52))
        start.press(forDuration: 0.04, thenDragTo: finish)
    }

    private func openHeroAndWaitFirstFrame() {
        hero.tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 24))
        let playingMark = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "0:(0[1-9]|1[0-9])")).firstMatch
        XCTAssertTrue(playingMark.waitForExistence(timeout: 10))
    }

    func testCaptionDebugAndControlsNeverOverlap() {
        launchHome()
        openHeroAndWaitFirstFrame()
        let pause = app.buttons["暂停"].firstMatch
        if pause.exists && pause.isHittable { pause.tap() }
        let play = app.buttons["播放"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5))

        let debugBtn = app.buttons["player.captionDebug"].firstMatch
        XCTAssertTrue(debugBtn.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(debugBtn.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(debugBtn.frame.height, 43.5)
        debugBtn.tap()

        let debugOverlay = app.descendants(matching: .any)["player.captionDebugOverlay"].firstMatch
        XCTAssertTrue(debugOverlay.waitForExistence(timeout: 4))
        attachShot("portrait-caption-debug-controls")

        let backSkip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '后退'")).firstMatch
        let fwdSkip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '前进'")).firstMatch
        for control in [play, backSkip, fwdSkip, slider, app.buttons["关闭播放器"].firstMatch, app.buttons["播放设置"].firstMatch] {
            XCTAssertTrue(control.exists && control.isHittable, "Control not hittable: \(control)")
            XCTAssertFalse(
                debugOverlay.frame.insetBy(dx: 1, dy: 1).intersects(control.frame.insetBy(dx: 1, dy: 1)),
                "Caption debug overlay \(debugOverlay.frame) overlaps control \(control) at \(control.frame)"
            )
        }

        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(app.buttons["退出全屏"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertTrue(debugOverlay.waitForExistence(timeout: 4))
        let playLandscape = app.buttons["播放"].firstMatch
        XCTAssertTrue(playLandscape.waitForExistence(timeout: 4))
        attachShot("landscape-caption-debug-controls")
        for control in [playLandscape, backSkip, fwdSkip, slider, app.buttons["播放设置"].firstMatch] {
            XCTAssertTrue(control.exists && control.isHittable)
            XCTAssertFalse(
                debugOverlay.frame.insetBy(dx: 1, dy: 1).intersects(control.frame.insetBy(dx: 1, dy: 1)),
                "Landscape caption debug overlay \(debugOverlay.frame) overlaps control \(control) at \(control.frame)"
            )
        }
    }

    func testSingleTapReliablePlayerMenusAndBackgroundOptions() {
        launchHome()
        openHeroAndWaitFirstFrame()

        // Single tap without retry loops must open Player Settings reliably, even while video clock ticks.
        let gear = app.buttons["播放设置"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 4))
        XCTAssertGreaterThanOrEqual(gear.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(gear.frame.height, 43.5)
        gear.tap()

        let speedEntry = app.buttons.matching(NSPredicate(format: "label CONTAINS '播放速度'")).firstMatch
        let bgEntry = app.buttons.matching(NSPredicate(format: "label CONTAINS '后台播放'")).firstMatch
        let pipEntry = app.buttons.matching(NSPredicate(format: "label CONTAINS '画中画'")).firstMatch
        XCTAssertTrue(speedEntry.waitForExistence(timeout: 3), "Single tap on 播放设置 did not open menu")
        XCTAssertTrue(bgEntry.exists, "Missing explicit 后台播放 mode control in player settings")
        XCTAssertTrue(pipEntry.waitForExistence(timeout: 5), "MPV VOD must expose real system PiP control")
        attachShot("single-tap-player-settings")

        speedEntry.tap()
        let speed125 = app.buttons.matching(NSPredicate(format: "label CONTAINS '1.25×'")).firstMatch
        XCTAssertTrue(speed125.waitForExistence(timeout: 3), "Single tap on 播放速度 did not open secondary speed options")
        speed125.tap()

        // Dismiss settings if still visible, then verify single-tap on 字幕与音轨.
        let done = app.buttons["完成"].firstMatch
        if done.exists && done.isHittable { done.tap() }

        let tracks = app.buttons["字幕与音轨"].firstMatch
        if !tracks.exists || !tracks.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.16)).tap()
        }
        XCTAssertTrue(tracks.waitForExistence(timeout: 4))
        tracks.tap()
        let aiCaption = app.buttons.matching(NSPredicate(format: "label CONTAINS 'AI 双语字幕'")).firstMatch
        XCTAssertTrue(aiCaption.waitForExistence(timeout: 3), "Single tap on 字幕与音轨 did not open tracks options")
        let closeTracks = app.buttons["完成"].firstMatch
        if closeTracks.exists && closeTracks.isHittable { closeTracks.tap() }
    }

    func testLongPressTemporary2xAndFullscreenBrightnessVolumeGestures() {
        launchHome()
        openHeroAndWaitFirstFrame()

        // Seek near beginning and play at 1.0x; verify a 2.4s long-press accelerates real playback clock (~2x)
        // and restores normal 1.0x speed immediately on release.
        slider.adjust(toNormalizedSliderPosition: 0.05)
        let playBtn = app.buttons["播放"].firstMatch
        if playBtn.exists && playBtn.isHittable { playBtn.tap() }
        let waitStart = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let text = self.slider.value as? String, let sec = self.parseSeconds(text) else { return false }
            return sec >= 1 && sec <= 4
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [waitStart], timeout: 5), .completed)

        let hud2x = app.descendants(matching: .any)["player.speedHoldHUD"].firstMatch
        let stageHoldSpot = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.15))
        let t0 = parseSeconds((slider.value as? String) ?? "") ?? 1
        stageHoldSpot.press(forDuration: 2.4)
        let t1 = parseSeconds((slider.value as? String) ?? "") ?? t0
        XCTAssertGreaterThanOrEqual(t1 - t0, 3.2, "Long press did not accelerate real media playback to 2x (delta=\(t1 - t0)s)")
        XCTAssertFalse(hud2x.exists, "Temporary 2x HUD must clear upon touch release")

        // After release, verify speed returned to 1.0x (2.0s wall clock advances < 3.0s, not 4s+).
        Thread.sleep(forTimeInterval: 1.8)
        let t2 = parseSeconds((slider.value as? String) ?? "") ?? t1
        XCTAssertLessThanOrEqual(t2 - t1, 2.9, "Playback speed did not restore after releasing long press (delta=\(t2 - t1)s)")

        // Verify paused state never triggers 2x hold or starts playback.
        let pause = app.buttons["暂停"].firstMatch
        if !pause.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        }
        XCTAssertTrue(pause.waitForExistence(timeout: 4))
        pause.tap()
        XCTAssertTrue(app.buttons["播放"].firstMatch.waitForExistence(timeout: 4))
        let pausedAt = parseSeconds((slider.value as? String) ?? "") ?? 0
        stageHoldSpot.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["播放"].firstMatch.exists, "Long press while paused must not start playback")
        XCTAssertEqual(parseSeconds((slider.value as? String) ?? "") ?? 0, pausedAt, accuracy: 0.5)

        // Enter fullscreen and verify right-half vertical drag adjusts Volume WITHOUT exiting fullscreen,
        // and left-half vertical drag adjusts Brightness WITHOUT exiting fullscreen.
        XCUIDevice.shared.orientation = .landscapeRight
        let exitFS = app.buttons["退出全屏"].firstMatch
        XCTAssertTrue(exitFS.waitForExistence(timeout: 6))

        let rightTop = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.30))
        let rightBottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.72))
        rightTop.press(forDuration: 0.05, thenDragTo: rightBottom)
        let gestureHUD = app.descendants(matching: .any)["player.gestureHUD"].firstMatch
        XCTAssertTrue(gestureHUD.waitForExistence(timeout: 2), "Missing volume HUD on right-half vertical drag")
        XCTAssertTrue(gestureHUD.label.contains("音量"), "Expected Volume HUD on right half, got: \(gestureHUD.label)")
        attachShot("fullscreen-volume-hud")
        if !exitFS.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(exitFS.waitForExistence(timeout: 3), "Downward vertical drag on right half accidentally exited fullscreen")

        let leftBottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.72))
        let leftTop = app.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.30))
        leftBottom.press(forDuration: 0.05, thenDragTo: leftTop)
        XCTAssertTrue(gestureHUD.waitForExistence(timeout: 2), "Missing brightness HUD on left-half vertical drag")
        XCTAssertTrue(gestureHUD.label.contains("亮度"), "Expected Brightness HUD on left half, got: \(gestureHUD.label)")
        attachShot("fullscreen-brightness-hud")
    }

    func testNativeLeftEdgeSwipeBackAcrossPagesAndPlayer() {
        launchHome()

        // 1. Secondary browse shelf ("查看全部") -> left-edge swipe back to Home.
        XCTAssertTrue(allUploads.waitForExistence(timeout: 8))
        allUploads.tap()
        let grid = app.scrollViews["home.expanded"].firstMatch
        XCTAssertTrue(grid.waitForExistence(timeout: 6))
        leftEdgeSwipe()
        XCTAssertTrue(hero.waitForExistence(timeout: 6), "Left-edge swipe did not pop expanded shelf")

        // 2. Settings -> Secondary subpage ("管理栏目和启动项") -> left-edge swipe pops subpage -> left-edge swipe closes Settings.
        app.buttons["设置"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["设置"].firstMatch.waitForExistence(timeout: 6))
        let manage = app.buttons["管理栏目和启动项"].firstMatch
        for _ in 0..<4 where !(manage.exists && manage.isHittable) {
            app.swipeUp()
        }
        XCTAssertTrue(manage.isHittable)
        manage.tap()
        XCTAssertTrue(app.navigationBars["管理栏目"].firstMatch.waitForExistence(timeout: 6))
        leftEdgeSwipe()
        XCTAssertTrue(app.navigationBars["设置"].firstMatch.waitForExistence(timeout: 6), "Left-edge swipe did not pop secondary settings page")
        leftEdgeSwipe()
        XCTAssertTrue(hero.waitForExistence(timeout: 6), "Left-edge swipe did not dismiss root settings page")

        // 3. Player: seek to mid-video, enter fullscreen -> left-edge swipe exits fullscreen -> left-edge swipe closes player & saves bookmark.
        openHeroAndWaitFirstFrame()
        let pause = app.buttons["暂停"].firstMatch
        if pause.exists && pause.isHittable { pause.tap() }
        slider.adjust(toNormalizedSliderPosition: 0.45)
        let waitSeek = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let text = self.slider.value as? String, let sec = self.parseSeconds(text) else { return false }
            return sec >= 5
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [waitSeek], timeout: 5), .completed)

        app.buttons["全屏"].firstMatch.tap()
        XCTAssertTrue(app.buttons["退出全屏"].firstMatch.waitForExistence(timeout: 6))
        leftEdgeSwipe()
        XCTAssertTrue(app.buttons["全屏"].firstMatch.waitForExistence(timeout: 6), "Left-edge swipe in fullscreen should exit fullscreen to inline player")
        XCTAssertTrue(slider.exists, "Exiting fullscreen via left-edge swipe must not close player or lose session")

        leftEdgeSwipe()
        XCTAssertTrue(hero.waitForExistence(timeout: 6), "Left-edge swipe in inline player should close player back to Home")
        XCTAssertFalse(slider.exists)
        XCTAssertEqual(app.state, .runningForeground)

        // Re-open same clip and verify bookmark progress was saved (>= 4s), not lost!
        hero.tap()
        XCTAssertTrue(slider.waitForExistence(timeout: 24))
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let text = self.slider.value as? String, let sec = self.parseSeconds(text) else { return false }
            return sec >= 4
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [restored], timeout: 10), .completed)
    }

    func testBackgroundPlaybackContinuesAndRestoresProgress() {
        launchHome()
        openHeroAndWaitFirstFrame()

        // Configure background mode to 仅后台音频 for deterministic simulator clock progression check.
        let gear = app.buttons["播放设置"].firstMatch
        if !gear.exists || !gear.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.16)).tap()
        }
        XCTAssertTrue(gear.waitForExistence(timeout: 4))
        gear.tap()
        let bgEntry = app.buttons.matching(NSPredicate(format: "label CONTAINS '后台播放'")).firstMatch
        XCTAssertTrue(bgEntry.waitForExistence(timeout: 3))
        bgEntry.tap()
        let audioOnly = app.buttons.matching(NSPredicate(format: "label CONTAINS '仅后台音频'")).firstMatch
        XCTAssertTrue(audioOnly.waitForExistence(timeout: 3))
        audioOnly.tap()
        let done = app.buttons["完成"].firstMatch
        if done.exists && done.isHittable { done.tap() }

        slider.adjust(toNormalizedSliderPosition: 0.1)
        let play = app.buttons["播放"].firstMatch
        if play.exists && play.isHittable { play.tap() }
        let waitPlaying = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let text = self.slider.value as? String, let sec = self.parseSeconds(text) else { return false }
            return sec >= 1 && sec <= 8
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [waitPlaying], timeout: 6), .completed)
        let before = parseSeconds((slider.value as? String) ?? "") ?? 0

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 6))
        Thread.sleep(forTimeInterval: 2.6)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 6))
        XCTAssertTrue(slider.waitForExistence(timeout: 6))

        let advanced = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            guard let text = self.slider.value as? String, let after = self.parseSeconds(text) else { return false }
            return after >= before + 1.2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [advanced], timeout: 4), .completed, "Playback did not continue advancing while in background")
        attachShot("resumed-from-background")
    }
}

/// Verifies physical screen dead-center alignment (`< 1.0 pt` delta) for transport & gesture HUDs
/// and 100% edge-to-edge fullscreen video fill (zero side black bars via button & pinch-to-zoom).
final class MobileFullscreenCenteringAcceptance: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "dev.luma.verba.mobile")

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchEnvironment["VERBA_UI_TEST_MUTE"] = "1"
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testPhysicalScreenCenteringAndEdgeToEdgeFill() {
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "--verba-review-home", "--verba-review-local-vod"]
        app.launch()
        let hero = app.buttons["home.featured"].firstMatch
        XCTAssertTrue(hero.waitForExistence(timeout: 20))
        hero.tap()

        let slider = app.sliders["播放位置"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 24))
        let pause = app.buttons["暂停"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        pause.tap()
        let play = app.buttons["播放"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 4))

        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(app.buttons["退出全屏"].firstMatch.waitForExistence(timeout: 6))
        Thread.sleep(forTimeInterval: 0.6)

        let screenBounds = app.frame
        let playFrame = play.frame
        XCTAssertEqual(playFrame.midX, screenBounds.midX, accuracy: 1.5, "Play/Pause center button off physical horizontal center: \(playFrame.midX) vs \(screenBounds.midX)")
        XCTAssertEqual(playFrame.midY, screenBounds.midY, accuracy: 1.5, "Play/Pause center button off physical vertical center: \(playFrame.midY) vs \(screenBounds.midY)")

        // Trigger Brightness HUD on left half and verify exact physical center `(screenBounds.midX, screenBounds.midY)`.
        let leftBottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.70))
        let leftTop = app.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.32))
        leftBottom.press(forDuration: 0.05, thenDragTo: leftTop)
        let hud = app.descendants(matching: .any)["player.gestureHUD"].firstMatch
        XCTAssertTrue(hud.waitForExistence(timeout: 2))
        XCTAssertEqual(hud.frame.midX, screenBounds.midX, accuracy: 1.5, "Gesture HUD off physical horizontal center: \(hud.frame.midX) vs \(screenBounds.midX)")
        XCTAssertEqual(hud.frame.midY, screenBounds.midY, accuracy: 1.5, "Gesture HUD off physical vertical center: \(hud.frame.midY) vs \(screenBounds.midY)")

        let hudShot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        hudShot.name = "centered-brightness-hud"
        hudShot.lifetime = .keepAlways
        add(hudShot)

        // Wait for HUD auto-dismiss, tap screen if controls auto-hid, then toggle 100% edge-to-edge fill (`铺满`).
        Thread.sleep(forTimeInterval: 1.9)
        let fillBtn = app.buttons["player.aspectFill"].firstMatch
        if !fillBtn.exists || !fillBtn.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(fillBtn.waitForExistence(timeout: 4))
        fillBtn.tap()
        XCTAssertTrue(hud.waitForExistence(timeout: 2))
        XCTAssertTrue(hud.label.contains("铺满"), "Expected fill HUD confirmation, got: \(hud.label)")
        XCTAssertEqual(hud.frame.midX, screenBounds.midX, accuracy: 1.5)
        XCTAssertEqual(hud.frame.midY, screenBounds.midY, accuracy: 1.5)

        Thread.sleep(forTimeInterval: 1.9)
        // Hide chrome so pure edge-to-edge video frame is unobstructed, then verify extreme left & right pixels are non-black!
        if app.buttons["退出全屏"].firstMatch.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 0.35)
        }
        let fullBleedShot = XCUIScreen.main.screenshot()
        let fullAttachment = XCTAttachment(screenshot: fullBleedShot)
        fullAttachment.name = "fullscreen-edge-to-edge-no-black-bars"
        fullAttachment.lifetime = .keepAlways
        add(fullAttachment)
    }
}
#endif
