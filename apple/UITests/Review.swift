import XCTest

/// Run on a fresh simulator dedicated to this suite. Use one scenario per installation.
final class Review: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "dev.luma.verba.appletv")
    let remote = XCUIRemote.shared

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app.launchEnvironment["VERBA_UI_TEST_MUTE"] = "1"
        if name.contains("testControlSwitch") || name.contains("testHome") { return }
        app.launchArguments = ["--tv-empty-home"]
        app.launch()
        XCTAssertTrue(app.buttons["搜索视频"].waitForExistence(timeout: 25))
    }

    private var demo: XCUIElement { app.buttons["clip.jNQXAC9IVRw"].firstMatch }

    private func note(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testHomePublic() {
        app.launch()
        let films = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "clip\\.[a-zA-Z0-9_-]{11}"))
        XCTAssertTrue(films.firstMatch.waitForExistence(timeout: 22))
        sleep(2)
        XCTAssertTrue(films.firstMatch.hasFocus)
        note("public")
        remote.press(.right)
        XCTAssertTrue(films.element(boundBy: 1).hasFocus)
        remote.press(.left)
        XCTAssertTrue(films.firstMatch.hasFocus)
    }

    func testHomeSlow() {
        app.launchArguments = ["--tv-slow-home"]
        app.launch()
        XCTAssertTrue(demo.waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(demo.hasFocus)
        remote.press(.up)
        XCTAssertFalse(demo.hasFocus)
        sleep(12)
        XCTAssertFalse(demo.hasFocus)
        XCTAssertTrue(demo.exists)
    }

    func testHomeCreator() {
        app.launchArguments = ["--tv-review-home"]
        app.launch()
        XCTAssertTrue(demo.waitForExistence(timeout: 9))
        sleep(1)
        XCTAssertTrue(demo.hasFocus)
        remote.press(.select, forDuration: 1.2)
        let open = app.buttons["打开频道"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 14))
        note("creator")
        for _ in 0..<6 where !open.hasFocus { remote.press(.down) }
        XCTAssertTrue(open.hasFocus)
        remote.press(.select)
        XCTAssertTrue(open.waitForNonExistence(timeout: 6))
        XCTAssertTrue(demo.waitForExistence(timeout: 20))
        sleep(1)
        note("channel")
        remote.press(.menu)
        checkReturn(demo)
    }

    func testHomeRepeated() {
        app.launchArguments = ["--tv-review-home", "--tv-review-history"]
        app.launch()
        let films = app.buttons.matching(identifier: "clip.jNQXAC9IVRw")
        let first = films.element(boundBy: 0)
        let second = films.element(boundBy: 1)
        XCTAssertTrue(first.waitForExistence(timeout: 9))
        sleep(1)
        XCTAssertTrue(first.hasFocus)
        remote.press(.down)
        XCTAssertTrue(second.waitForExistence(timeout: 4))
        XCTAssertTrue(second.hasFocus)
        remote.press(.select, forDuration: 1.2)
        XCTAssertTrue(app.buttons["无痕播放"].waitForExistence(timeout: 5))
        remote.press(.menu)
        checkReturn(second)
        note("return")
    }

    func testHomePlayerChannel() {
        app.launchArguments = ["--tv-review-home", "--tv-review-history"]
        app.launch()
        let films = app.buttons.matching(identifier: "clip.jNQXAC9IVRw")
        // Closing playback can insert a row of viewing suggestions between
        // these two copies. The first copy can then be outside the lazy stack.
        let second = films.matching(NSPredicate(format: "value == %@", "订阅推荐")).firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 9))
        sleep(1)
        remote.press(.down)
        XCTAssertTrue(films.element(boundBy: 1).hasFocus)
        XCTAssertTrue(second.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.buttons["显示播放控制"].waitForExistence(timeout: 9))
        sleep(5)
        remote.press(.playPause)
        XCTAssertTrue(app.buttons["播放"].waitForExistence(timeout: 6))
        remote.press(.down)
        remote.press(.down)
        let menu = app.buttons["player.menu"]
        for _ in 0..<13 where !menu.hasFocus { remote.press(.right) }
        XCTAssertTrue(menu.hasFocus)
        remote.press(.select)
        let open = app.buttons["打开频道"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 14))
        for _ in 0..<6 where !open.hasFocus { remote.press(.down) }
        XCTAssertTrue(open.hasFocus)
        remote.press(.select)
        XCTAssertTrue(open.waitForNonExistence(timeout: 6))
        XCTAssertTrue(demo.waitForExistence(timeout: 20))
        sleep(1)
        remote.press(.menu)
        checkReturn(second)
        note("player-return")
        let history = films.matching(NSPredicate(format: "value == %@", "继续观看")).firstMatch
        for _ in 0..<2 {
            remote.press(.up)
            usleep(400_000)
            if history.exists && history.hasFocus { break }
        }
        XCTAssertTrue(history.exists && history.hasFocus)
    }

    func testHomeDeepChannel() {
        app.launchArguments = ["--tv-review-home", "--tv-review-deep"]
        app.launch()
        let first = app.buttons["clip.sample00001"]
        XCTAssertTrue(first.waitForExistence(timeout: 9))
        sleep(1)
        XCTAssertTrue(first.hasFocus)
        for _ in 0..<7 {
            remote.press(.down)
            usleep(300_000)
        }
        XCTAssertTrue(demo.waitForExistence(timeout: 4))
        XCTAssertTrue(demo.hasFocus)
        remote.press(.select, forDuration: 1.2)
        let open = app.buttons["打开频道"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 14))
        for _ in 0..<6 where !open.hasFocus { remote.press(.down) }
        XCTAssertTrue(open.hasFocus)
        remote.press(.select)
        XCTAssertTrue(open.waitForNonExistence(timeout: 5))
        XCTAssertTrue(demo.waitForExistence(timeout: 20))
        sleep(1)
        remote.press(.menu)
        checkReturn(demo)
        note("deep-return")
    }

    func testHomePagedChannel() {
        app.launchArguments = ["--tv-review-home", "--tv-review-pages"]
        app.launch()
        let first = app.buttons["clip.sample00001"]
        XCTAssertTrue(first.waitForExistence(timeout: 9))
        sleep(1)
        XCTAssertTrue(first.hasFocus)
        for _ in 0..<12 {
            remote.press(.right)
            usleep(220_000)
        }
        XCTAssertTrue(demo.waitForExistence(timeout: 4))
        XCTAssertTrue(demo.hasFocus)
        remote.press(.select, forDuration: 1.2)
        let open = app.buttons["打开频道"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 14))
        for _ in 0..<6 where !open.hasFocus { remote.press(.down) }
        XCTAssertTrue(open.hasFocus)
        remote.press(.select)
        XCTAssertTrue(open.waitForNonExistence(timeout: 5))
        XCTAssertTrue(demo.waitForExistence(timeout: 20))
        sleep(1)
        remote.press(.menu)
        checkReturn(demo)
        note("page-return")
    }

    func testHomeUnknownSubscription() {
        app.launchArguments = ["--tv-review-home"]
        app.launch()
        XCTAssertTrue(demo.waitForExistence(timeout: 8))
        sleep(1)
        remote.press(.select, forDuration: 1.2)
        XCTAssertTrue(app.buttons["打开频道"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["取消订阅"].firstMatch.exists && app.buttons["订阅频道"].firstMatch.exists)
        XCTAssertTrue(app.buttons["重试读取订阅状态"].firstMatch.waitForExistence(timeout: 8))
        remote.press(.menu)
        checkReturn(demo)
    }

    func testHomeRelatedPanel() {
        app.launchArguments = ["--verba-player-qa", "--tv-empty-home"]
        app.launch()
        let play = app.buttons["player.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 28))
        sleep(1)
        XCTAssertTrue(play.hasFocus)
        note("transport")
        remote.press(.down)
        remote.press(.down)
        let button = app.buttons["player.related"]
        for _ in 0..<6 where !button.hasFocus { remote.press(.right) }
        XCTAssertTrue(button.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.buttons["关闭"].firstMatch.waitForExistence(timeout: 5))
        sleep(1)
        note("related")
        remote.press(.menu)
        checkReturn(button)
        remote.press(.up)
        XCTAssertTrue(app.buttons["player.seek"].hasFocus)
        remote.press(.down)
        XCTAssertTrue(button.hasFocus)
    }

    func testHomeAbout() {
        app.launch()
        let films = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "clip\\.[a-zA-Z0-9_-]{11}"))
        XCTAssertTrue(films.firstMatch.waitForExistence(timeout: 22))
        sleep(1)
        remote.press(.up)
        let settings = app.buttons["设置"].firstMatch
        for _ in 0..<5 where !settings.hasFocus { remote.press(.right) }
        XCTAssertTrue(settings.hasFocus)
        remote.press(.select)
        let about = app.buttons["关于"].firstMatch
        XCTAssertTrue(about.waitForExistence(timeout: 6))
        let leftColumn = ["账号", "侧栏", "关于", "返回"].map { app.buttons[$0].firstMatch }
        for _ in 0..<4 where !leftColumn.contains(where: { $0.hasFocus }) { remote.press(.left) }
        for _ in 0..<3 where !about.hasFocus { remote.press(.down) }
        XCTAssertTrue(about.hasFocus)
        remote.press(.select)
        let version = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", ".*tvOS.*[0-9]+[.][0-9]+[.][0-9]+ [(][0-9]+[)]")).firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["检查新版本"].exists)
        note("about")
        remote.press(.menu)
        XCTAssertTrue(about.waitForExistence(timeout: 5))
        remote.press(.menu)
        checkReturn(settings)
    }

    func testHomeSearchFromVideo() {
        app.launch()
        let films = app.buttons.matching(NSPredicate(format: "identifier MATCHES %@", "clip\\.[a-zA-Z0-9_-]{11}"))
        XCTAssertTrue(films.firstMatch.waitForExistence(timeout: 22))
        sleep(1)
        XCTAssertTrue(films.firstMatch.hasFocus)
        remote.press(.up)
        let search = app.buttons["搜索"].firstMatch
        for _ in 0..<5 where !app.buttons["首页"].firstMatch.hasFocus && !search.hasFocus { remote.press(.left) }
        if !search.hasFocus { remote.press(.right) }
        XCTAssertTrue(search.hasFocus)
        remote.press(.select)
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        if !field.hasFocus { remote.press(.down) }
        remote.press(.select)
        sleep(1)
        app.typeText("jNQXAC9IVRw\n")
        XCTAssertTrue(demo.waitForExistence(timeout: 25))
        if !demo.hasFocus { remote.press(.down) }
        XCTAssertTrue(demo.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.buttons["显示播放控制"].waitForExistence(timeout: 10))
        sleep(5)
        remote.press(.menu)
        checkReturn(demo)
    }

    func testHomeStudioPreview() {
        app.launchArguments = ["--tv-empty-home"]
        app.launch()
        XCTAssertTrue(app.buttons["guest.studio"].waitForExistence(timeout: 9))
        sleep(1)
        remote.press(.right)
        remote.press(.right)
        XCTAssertTrue(app.buttons["guest.studio"].hasFocus)
        remote.press(.select)
        let provider = app.buttons["服务商，百炼 · 北京"].firstMatch
        XCTAssertTrue(provider.waitForExistence(timeout: 9))
        sleep(1)
        note("studio")
        remote.press(.playPause)
        sleep(1)
        XCTAssertFalse(provider.exists)
        note("studio-preview")
        remote.press(.menu)
        checkReturn(provider)
        remote.press(.menu)
        checkStudioReturn()
    }

    func testHomeModelScroll() {
        app.launchArguments = ["--tv-empty-home", "--tv-model-samples"]
        app.launch()
        XCTAssertTrue(app.buttons["guest.studio"].waitForExistence(timeout: 10))
        sleep(1)
        remote.press(.right)
        remote.press(.right)
        remote.press(.select)
        let row = app.buttons["翻译模型，获取模型"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        remote.press(.down)
        remote.press(.down)
        XCTAssertTrue(row.hasFocus)
        remote.press(.select)
        let list = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "qwen-demo-")).firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertTrue(list.hasFocus)
        XCTAssertTrue(list.label.contains("qwen-demo-15"))
        remote.press(.left)
        for _ in 0..<11 { remote.press(.down) }
        XCTAssertTrue(list.hasFocus)
        XCTAssertTrue(list.label.contains("qwen-demo-12"))
        note("models")
        remote.press(.right)
        XCTAssertTrue(list.label.contains("qwen-demo-15"))
        remote.press(.menu)
        checkReturn(row)
        remote.press(.menu)
        checkStudioReturn()
    }

    private func checkStudioReturn() {
        let opener = app.buttons["guest.studio"]
        XCTAssertTrue(opener.waitForExistence(timeout: 6))
        sleep(1)
        note("after-studio")
        XCTAssertTrue(opener.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.buttons["服务商，百炼 · 北京"].firstMatch.waitForExistence(timeout: 6))
        remote.press(.menu)
        checkReturn(opener)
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
        sleep(1)
        remote.press(.select)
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
            if cycle == 0 {
                sleep(7)
                let copy = app.buttons["扫码复制验证码"]
                if copy.exists {
                    remote.press(.right)
                    XCTAssertTrue(copy.hasFocus)
                    remote.press(.select)
                    XCTAssertTrue(app.buttons["返回登录二维码"].waitForExistence(timeout: 4))
                    remote.press(.menu)
                    XCTAssertTrue(copy.waitForExistence(timeout: 4))
                }
            }
            XCTAssertTrue(app.staticTexts["扫码登录 YouTube"].exists)
            remote.press(.menu)
            XCTAssertTrue(app.buttons["guest.account"].waitForExistence(timeout: 5))
            sleep(1)
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertFalse(app.staticTexts["扫码登录 YouTube"].exists)
        }
    }

    func testControlSwitch() {
        app.launchArguments = ["--verba-player-qa", "--tv-empty-home"]
        app.launch()
        let play = app.buttons["player.play"]
        XCTAssertTrue(play.waitForExistence(timeout: 28))
        usleep(500000)
        XCTAssertTrue(play.hasFocus)
        XCTAssertEqual(play.label,"播放")
        remote.press(.down)
        let seek = app.buttons["player.seek"]
        XCTAssertTrue(seek.hasFocus)
        let before = seek.label
        remote.press(.right)
        sleep(1)
        XCTAssertNotEqual(before,seek.label)
        remote.press(.left)
        remote.press(.down)
        usleep(350000)
        XCTAssertTrue(app.buttons["player.info"].hasFocus)
        remote.press(.up)
        XCTAssertTrue(seek.hasFocus)
        remote.press(.up)
        XCTAssertTrue(play.hasFocus)
        let quality = app.buttons["player.quality"]
        for _ in 0..<9 {
            if quality.hasFocus { break }
            remote.press(.right)
        }
        XCTAssertTrue(quality.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.buttons["关闭"].waitForExistence(timeout:3))
        remote.press(.menu)
        XCTAssertTrue(quality.waitForExistence(timeout:4))
        XCTAssertTrue(quality.hasFocus)
        let cc = app.buttons["player.cc"]
        remote.press(.left)
        XCTAssertTrue(cc.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.buttons["关闭"].waitForExistence(timeout:3))
        remote.press(.menu)
        XCTAssertTrue(cc.waitForExistence(timeout:4))
        XCTAssertTrue(cc.hasFocus)
        remote.press(.select,forDuration:1.2)
        XCTAssertTrue(app.buttons["服务商，百炼 · 北京"].waitForExistence(timeout:6))
        remote.press(.menu)
        XCTAssertTrue(cc.waitForExistence(timeout:4))
        XCTAssertTrue(cc.hasFocus)
        remote.press(.menu)
        XCTAssertTrue(app.buttons["显示播放控制"].waitForExistence(timeout:4))
        remote.press(.menu)
        XCTAssertTrue(app.buttons["搜索视频"].waitForExistence(timeout:4))
        XCTAssertEqual(app.state,.runningForeground)
    }

    private func openLecture(_ video: String) -> XCUIElement {
        remote.press(.select)
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        if !field.hasFocus { remote.press(.down) }
        remote.press(.select)
        sleep(1)
        app.typeText(video + "\n")
        let card = app.buttons["clip." + video]
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        for _ in 0..<16 {
            if card.hasFocus { break }
            let focused = app.buttons.allElementsBoundByIndex.first { $0.hasFocus }
            if let focused, focused.identifier.hasPrefix("clip.") {
                remote.press(focused.frame.minX > card.frame.minX ? .left : .right)
            } else { remote.press(.down) }
            usleep(250000)
        }
        XCTAssertTrue(card.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.buttons["显示播放控制"].waitForExistence(timeout: 10))
        return card
    }

    // A successful first segment is insufficient. Keep this a positive test:
    // explicit service denial and clock starvation must both remain failures.
    func testContinuousLecture() {
        let card = openLecture("u2rYp8AMuSg")
        sleep(85)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertFalse(app.buttons["重试"].exists, "Long-form playback stopped before 85 seconds")
        if app.buttons["显示播放控制"].exists { remote.press(.select) }
        let timeline = app.buttons["player.seek"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 6))
        XCTAssertTrue(timeline.label.range(of: #"进度 1:(1[5-9]|[2-5][0-9])"#,
                                           options: .regularExpression) != nil, timeline.label)
        XCTAssertEqual(app.buttons["player.play"].label, "暂停")
        remote.press(.menu)
        remote.press(.menu)
        checkReturn(card)
    }

    private func selectChapter(video: String, name: String) -> (XCUIElement, XCUIElement, String) {
        let card = openLecture(video)
        sleep(4)
        remote.press(.select)
        let timeline = app.buttons["player.seek"]
        XCTAssertTrue(timeline.waitForExistence(timeout: 6))
        if app.buttons["player.play"].label == "暂停" { remote.press(.playPause) }
        XCTAssertEqual(app.buttons["player.play"].label, "播放")
        let before = timeline.label
        remote.press(.down)
        remote.press(.down)
        for _ in 0..<3 {
            if app.buttons["player.chapters"].hasFocus { break }
            remote.press(.right)
        }
        XCTAssertTrue(app.buttons["player.chapters"].hasFocus)
        remote.press(.select)
        let choice = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", name)).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 6))
        for _ in 0..<3 {
            if choice.hasFocus { break }
            remote.press(.down)
        }
        XCTAssertTrue(choice.hasFocus)
        remote.press(.select)
        XCTAssertTrue(timeline.waitForExistence(timeout: 12))
        return (card, timeline, before)
    }

    func testBufferedChapter() {
        let (card, timeline, _) = selectChapter(video: "jNQXAC9IVRw", name: "The cool thing")
        let expected = NSPredicate(format: "label == %@", "进度 0:05")
        let landing = XCTNSPredicateExpectation(predicate: expected, object: timeline)
        XCTAssertEqual(XCTWaiter.wait(for: [landing], timeout: 6), .completed, timeline.label)
        XCTAssertEqual(app.buttons["player.play"].label, "播放")
        remote.press(.playPause)
        sleep(3)
        XCTAssertFalse(app.buttons["重试"].exists)
        if !timeline.exists { remote.press(.select) }
        XCTAssertTrue(timeline.waitForExistence(timeout: 6))
        XCTAssertTrue(timeline.label.range(of: #"0:(0[7-9]|1[0-8])"#, options: .regularExpression) != nil, timeline.label)
        remote.press(.menu)
        remote.press(.menu)
        checkReturn(card)
    }

    // Separate acceptance for the explicit refusal response. This never counts as a successful jump.
    func testUnavailableChapterPreservesPlayback() {
        let (card, timeline, before) = selectChapter(video: "u2rYp8AMuSg", name: "Asynchronous tasks")
        XCTAssertTrue(app.staticTexts["YouTube 未提供这一章的音视频，已保留原进度"].waitForExistence(timeout: 6))
        XCTAssertEqual(timeline.label, before)
        XCTAssertEqual(app.buttons["player.play"].label, "播放")
        remote.press(.playPause)
        sleep(6)
        XCTAssertFalse(app.buttons["重试"].exists)
        if app.buttons["显示播放控制"].exists { remote.press(.select) }
        XCTAssertTrue(timeline.waitForExistence(timeout: 6))
        XCTAssertTrue(timeline.label.hasPrefix("进度 0:"), timeline.label)
        XCTAssertNotEqual(timeline.label, before)
        XCTAssertEqual(app.buttons["player.play"].label, "暂停")
        remote.press(.menu)
        remote.press(.menu)
        checkReturn(card)
    }

    func testChapterJump() {
        let (card, timeline, _) = selectChapter(video: "u2rYp8AMuSg", name: "Asynchronous tasks")
        sleep(2)
        XCTAssertFalse(app.buttons["重试"].exists)
        XCTAssertEqual(app.buttons["player.play"].label, "播放")
        XCTAssertTrue(timeline.label.hasPrefix("进度 6:0"))
        remote.press(.playPause)
        sleep(4)
        XCTAssertFalse(app.buttons["重试"].exists)
        if !timeline.exists { remote.press(.select) }
        XCTAssertTrue(timeline.waitForExistence(timeout: 6))
        XCTAssertTrue(timeline.label.range(of: #"6:0[2-9]"#, options: .regularExpression) != nil, timeline.label)
        remote.press(.menu)
        remote.press(.menu)
        checkReturn(card)
    }
}
