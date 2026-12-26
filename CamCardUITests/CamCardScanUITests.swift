import XCTest

/// B20 扫描组：Debug 合成名片图 → 真实校正/Vision/抽取 → 人工修改 → 保存 → 重启。
/// 系统相册选择（T05）不在本组；该路径仍标未测。
final class CamCardScanUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        ["-CamCardUITestFixtureCard"]
    }

    func testInjectedCardRunsRealPipelineAndPersists() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addPhoto")

        // Debug 注入的合成图先进入采集确认页，必须显式确认才进入校正。
        XCTAssertTrue(waitFor("capture.confirmButton", timeout: 60), "未出现采集确认")
        attachScreenshot("scan-capture-confirm")
        tapWhenReady("capture.confirmButton")

        // 检测失败时整图继续；成功时先确认边界，两者都会进入「已生成处理图」再启动识别。
        if element("rectify.notDetectedView").waitForExistence(timeout: 45) {
            attachScreenshot("scan-not-detected")
            tapWhenReady("rectify.fullFrameButton")
        } else if element("rectify.confirmButton").waitForExistence(timeout: 30) {
            tapWhenReady("rectify.confirmButton")
        }
        XCTAssertTrue(waitFor("rectify.startOCRButton", timeout: 90), "未出现启动识别按钮")
        attachScreenshot("scan-ready")
        tapWhenReady("rectify.startOCRButton")

        // 识别成功页需要点「下一步：字段抽取」，抽取详情页再点「下一步：人工校对」。
        XCTAssertTrue(waitFor("ocr.extractButton", timeout: 120), "识别未完成")
        attachScreenshot("scan-ocr")
        scrollTo("ocr.extractButton")
        tapWhenReady("ocr.extractButton")

        XCTAssertTrue(waitFor("extraction.proceedButton", timeout: 120), "未出现字段抽取页")
        attachScreenshot("scan-extraction")
        scrollTo("extraction.proceedButton")
        tapWhenReady("extraction.proceedButton")

        XCTAssertTrue(waitFor("verification.saveButton", timeout: 120), "未进入校对页")
        attachScreenshot("scan-verification")

        // 人工校对：在识别页追加一个手机号（不覆盖 OCR 原值），保存后核对详情。
        scrollTo("verification.field.mobile.newValue")
        if element("verification.field.mobile.newValue").exists {
            type("13900001111", into: "verification.field.mobile.newValue")
            tapWhenReady("verification.field.mobile.append")
            XCTAssertTrue(waitFor("verification.field.mobile.value.1"), "追加手机号失败")
        }
        attachScreenshot("scan-verification-edited")

        tapWhenReady("verification.saveButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 120), "保存后未回到名片夹")
        XCTAssertEqual(app.cells.count, 1)
        attachScreenshot("scan-saved-list")

        openFirstCard()
        XCTAssertTrue(waitFor("detail.name", timeout: 60), "保存后未进入详情")
        XCTAssertTrue(element("detail.name").label.contains("林晓舟"))
        attachScreenshot("scan-detail")

        XCTAssertTrue(waitFor("detail.imagePicker"), "扫描记录缺少图像切换")
        scrollTo("detail.mobile.1")
        XCTAssertTrue(waitFor("detail.mobile.1"), "保存后未保留追加的手机号")
        scrollTo("detail.originalImage")
        XCTAssertTrue(element("detail.originalImage").exists || element("detail.processedImage").exists)
        let processed = element("detail.imagePicker").buttons.element(boundBy: 1)
        if processed.exists {
            processed.tap()
            XCTAssertTrue(waitFor("detail.processedImage"))
        }
        attachScreenshot("scan-detail-images")

        relaunch()
        openFirstCard()
        XCTAssertTrue(waitFor("detail.imagePicker"))
        scrollTo("detail.originalImage")
        XCTAssertTrue(waitFor("detail.originalImage"))
        XCTAssertTrue(element("detail.name").label.contains("林晓舟"))
        attachScreenshot("scan-relaunch")
    }
}
