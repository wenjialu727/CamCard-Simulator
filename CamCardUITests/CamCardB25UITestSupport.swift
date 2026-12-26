import XCTest

/// B25：五组验收共用路径。只复用生产界面标识与真实保存路径，不新增业务入口。
extension CamCardUITestCase {

    func confirmDetectedOrFallback() {
        let missing = element("rectify.notDetectedView")
        let confirm = element("rectify.confirmButton")
        let ready = NSPredicate { _, _ in missing.exists || confirm.exists }
        let target = XCTNSPredicateExpectation(predicate: ready, object: app)
        XCTAssertEqual(XCTWaiter.wait(for: [target], timeout: 75), .completed)
        tapWhenReady(missing.exists ? "rectify.fullFrameButton" : "rectify.confirmButton")
    }

    func tapVisibleNext(_ id: String) {
        let button = element(id)
        for _ in 0..<7 {
            if button.exists && button.isHittable && button.frame.maxY < app.frame.maxY - 90 { break }
            app.swipeUp()
        }
        XCTAssertTrue(button.isHittable, "下一步按钮不可点：\(id)")
        button.tap()
    }

    /// 受控 OCR + 合成夹具：采集确认 → 校正 → 识别 → 抽取 → 校对页。
    func proceedToVerificationThroughControlledScan() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addPhoto")
        XCTAssertTrue(waitFor("capture.confirmButton", timeout: 60), "未出现采集确认")
        tapWhenReady("capture.confirmButton")

        confirmDetectedOrFallback()
        XCTAssertTrue(waitFor("rectify.startOCRButton", timeout: 90), "未出现开始识别")
        tapWhenReady("rectify.startOCRButton")
        XCTAssertTrue(waitFor("ocr.extractButton", timeout: 120), "识别未完成")
        tapVisibleNext("ocr.extractButton")
        XCTAssertTrue(waitFor("extraction.proceedButton", timeout: 120), "未出现抽取结果")
        tapVisibleNext("extraction.proceedButton")
        XCTAssertTrue(waitFor("verification.saveButton", timeout: 120), "未进入校对页")
    }

    /// 列表行是按卡片合并的无障碍元素，用标签包含关系定位，避免按第一行盲点。
    func libraryCell(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "library.row.", text)).firstMatch
    }

    func openLibraryCard(containing text: String) {
        let cell = libraryCell(containing: text)
        XCTAssertTrue(cell.waitForExistence(timeout: 15), "未找到包含「\(text)」的名片")
        cell.tap()
        XCTAssertTrue(waitFor("detail.name", timeout: 20), "未进入详情")
    }

    func assertDetail(_ identifier: String, contains value: String) {
        scrollTo(identifier)
        let row = element(identifier)
        XCTAssertTrue(row.waitForExistence(timeout: 15), "缺少 \(identifier)")
        XCTAssertTrue(row.label.contains(value), "\(identifier) 未包含期望值「\(value)」，实际「\(row.label)」")
    }

    func countOfElements(identifier: String) -> Int {
        app.descendants(matching: .any).matching(identifier: identifier).count
    }

    /// 详情双图切换：原图与处理图都必须出现。
    func assertBothImagesSwitchable(screenshotPrefix: String) {
        let picker = element("detail.imagePicker")
        for _ in 0..<8 {
            if picker.exists && picker.isHittable {
                break
            }
            app.swipeDown()
        }
        XCTAssertTrue(waitFor("detail.imagePicker"), "缺少双图切换")
        let original = picker.buttons.element(boundBy: 0)
        let processed = picker.buttons.element(boundBy: 1)
        XCTAssertTrue(original.waitForExistence(timeout: 10), "缺少原图切换")
        XCTAssertTrue(processed.waitForExistence(timeout: 10), "缺少处理图切换")
        original.tap()
        XCTAssertTrue(waitFor("detail.originalImage"))
        attachScreenshot("\(screenshotPrefix)-original")
        processed.tap()
        XCTAssertTrue(waitFor("detail.processedImage"))
        attachScreenshot("\(screenshotPrefix)-processed")
    }

    /// 关闭本 App 自己弹出的「提示」或系统提示；没有提示时原样返回。
    @discardableResult
    func dismissAlertIfPresent(timeout: TimeInterval = 3) -> Bool {
        let known = app.buttons["知道了"]
        if known.waitForExistence(timeout: timeout) {
            known.tap()
            return true
        }
        let alert = app.alerts.firstMatch
        if alert.exists, alert.buttons.count > 0 {
            alert.buttons.element(boundBy: 0).tap()
            return true
        }
        return false
    }
}
