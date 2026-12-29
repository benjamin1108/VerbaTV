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
}
