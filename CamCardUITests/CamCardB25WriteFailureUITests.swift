import XCTest

/// B25 组 D-1：T20-g。单信封提交前注入一次失败 → 可见提示、草稿保留、重启零新增。
final class CamCardB25EnvelopeFailureUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        ["-CamCardUITestEvidence"]
    }

    func testEnvelopeWriteFailureKeepsDraftThenRelaunchShowsNoNewRecord() {
        createManualCard(name: "既有卡", company: "既有公司")
        XCTAssertEqual(app.cells.count, 1)

        // 先建既有卡再启用注入，确保失败落在目标提交点而不是前面的手录保存。
        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestFixtureCard",
            "-CamCardUITestControlledOCR",
            "-CamCardUITestFailWrite",
            "card-envelope",
            "-CamCardUITestSnapshotOnLaunch",
            "before-failure"
        ])

        proceedToVerificationThroughControlledScan()
        replaceText("沈青禾（写失败）", in: "verification.field.name.value")
        tapWhenReady("verification.saveButton")

        XCTAssertTrue(app.alerts["保存未能完成"].waitForExistence(timeout: 120), "未出现保存失败提示")
        let reason = app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "B25 注入")).firstMatch
        XCTAssertTrue(reason.waitForExistence(timeout: 8), "保存提示缺少注入原因")
        attachScreenshot("b25-d1-save-alert")
        XCTAssertTrue(dismissAlertIfPresent(timeout: 10), "未能关闭保存失败提示")
        // 键盘聚焦姓名时，顶部错误横幅可能在视口上方。
        for _ in 0..<3 {
            if element("verification.errorMessage").exists { break }
            app.swipeDown()
        }
        XCTAssertTrue(waitFor("verification.errorMessage", timeout: 15), "写失败未显示可见提示")
        XCTAssertTrue(waitFor("verification.saveButton"), "失败后校对页应保留")
        XCTAssertEqual(
            element("verification.field.name.value").value as? String,
            "沈青禾（写失败）",
            "失败后草稿未保留"
        )
        attachScreenshot("b25-d1-visible-failure")

        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "after-failure"
        ])
        XCTAssertEqual(app.cells.count, 1, "写失败后重启不应新增记录")
        openLibraryCard(containing: "既有卡")
        assertDetail("detail.company", contains: "既有公司")
        attachScreenshot("b25-d1-library-unchanged")
    }
}

/// B25 组 D-2：T20-g。处理图临时写入前注入一次失败 → 识别页可见提示 → 同会话重试只成功一次。
final class CamCardB25SessionImageFailureUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        [
            "-CamCardUITestFixtureCard",
            "-CamCardUITestControlledOCR",
            "-CamCardUITestFailWrite",
            "session-image",
            "-CamCardUITestEvidence"
        ]
    }

    func testSessionImageWriteFailureRetriesOnceThenSavesExactlyOne() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addPhoto")
        XCTAssertTrue(waitFor("capture.confirmButton", timeout: 60))
        tapWhenReady("capture.confirmButton")
        confirmDetectedOrFallback()
        XCTAssertTrue(waitFor("rectify.startOCRButton", timeout: 90))
        tapWhenReady("rectify.startOCRButton")

        XCTAssertTrue(waitFor("ocr.failedView", timeout: 120), "处理图写入失败未显示在识别页")
        let cause = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "B25 注入：处理图临时写入失败")).firstMatch
        XCTAssertTrue(cause.waitForExistence(timeout: 10), "处理图写入失败原因不可读")
        attachScreenshot("b25-d2-visible-failure")

        let retry = app.buttons["重新识别"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        retry.tap()
        XCTAssertTrue(waitFor("ocr.extractButton", timeout: 120), "重试后未完成识别")
        tapVisibleNext("ocr.extractButton")
        XCTAssertTrue(waitFor("extraction.proceedButton", timeout: 120))
        tapVisibleNext("extraction.proceedButton")
        XCTAssertTrue(waitFor("verification.saveButton", timeout: 120))

        tapWhenReady("verification.saveButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 120))
        XCTAssertEqual(app.cells.count, 1, "重试路径只应新增一条记录")
        attachScreenshot("b25-d2-saved-list")

        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "after-retry"
        ])
        XCTAssertEqual(app.cells.count, 1, "重启后仍应只有一条")
        openLibraryCard(containing: "沈青禾")
        assertDetail("detail.mobile.0", contains: "13712345678")
        assertDetail("detail.website", contains: "—")
        assertBothImagesSwitchable(screenshotPrefix: "b25-d2")
        attachScreenshot("b25-d2-saved-detail")
    }
}
