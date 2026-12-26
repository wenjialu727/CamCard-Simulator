import XCTest

/// B22 T09/T10：可控 OCR 证据只替代引擎输出，生产解析、校对、保存、重读与双图均为真实路径。
final class CamCardFieldFlowUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        ["-CamCardUITestFixtureCard", "-CamCardUITestControlledOCR"]
    }

    func testControlledExtractionCorrectionRelaunchKeepsEveryValueAndBothImages() {
        proceedToVerification()

        XCTAssertTrue(waitFor("verification.saveButton", timeout: 120))
        assertField("verification.field.mobile.value.0", equals: "13712345678")
        assertField("verification.field.mobile.value.1", equals: "13987654321")
        assertField("verification.field.phone.value.0", equals: "0571-87654321")
        assertField("verification.field.fax.value.0", equals: "0571-87654322")
        assertField("verification.field.email.value.0", equals: "shen.qinghe@example.net")
        assertField("verification.field.email.value.1", equals: "qinghe.work@example.org")
        attachScreenshot("t09-t10-controlled-extraction")

        replaceText("沈青禾（已校对）", in: "verification.field.name.value")
        replaceText("霁川航线科技（校对）有限公司", in: "verification.field.company.value")
        scrollTo("verification.field.website.value")
        replaceText("", in: "verification.field.website.value")

        scrollTo("verification.field.mobile.newValue")
        type("13655554444", into: "verification.field.mobile.newValue")
        tapWhenReady("verification.field.mobile.append")
        assertField("verification.field.mobile.value.2", equals: "13655554444")
        scrollTo("verification.field.notes.value")
        type("B22 人工备注", into: "verification.field.notes.value")
        attachScreenshot("t09-t10-verification-edited")

        tapWhenReady("verification.saveButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 120))
        XCTAssertEqual(app.cells.count, 1)
        openFirstCard()
        verifyBothImages()
        assertSavedDetail()

        scrollTo("detail.tagField")
        type("B22重点", into: "detail.tagField")
        tapWhenReady("detail.addTagButton")
        scrollTo("detail.tag.B22重点")
        XCTAssertTrue(waitFor("detail.tag.B22重点"))
        verifyBothImages()
        attachScreenshot("t09-t10-detail-before-relaunch")

        relaunch()
        openFirstCard()
        verifyBothImages()
        assertSavedDetail()
        scrollTo("detail.tag.B22重点")
        XCTAssertTrue(waitFor("detail.tag.B22重点"))
        attachScreenshot("t09-t10-detail-after-relaunch")
    }

    private func proceedToVerification() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addPhoto")
        XCTAssertTrue(waitFor("capture.confirmButton", timeout: 60))
        tapWhenReady("capture.confirmButton")

        if element("rectify.notDetectedView").waitForExistence(timeout: 45) {
            tapWhenReady("rectify.fullFrameButton")
        } else {
            XCTAssertTrue(waitFor("rectify.confirmButton", timeout: 30))
            tapWhenReady("rectify.confirmButton")
        }
        XCTAssertTrue(waitFor("rectify.startOCRButton", timeout: 90))
        tapWhenReady("rectify.startOCRButton")
        XCTAssertTrue(waitFor("ocr.extractButton", timeout: 120))
        scrollTo("ocr.extractButton")
        tapWhenReady("ocr.extractButton")
        XCTAssertTrue(waitFor("extraction.proceedButton", timeout: 120))
        XCTAssertTrue(waitFor("extraction.emptyValue.website"), "生产解析结果应有空 Website")
        attachScreenshot("t09-empty-website-extraction")
        scrollTo("extraction.proceedButton")
        tapWhenReady("extraction.proceedButton")
    }

    private func assertSavedDetail() {
        let expected: [(String, String)] = [
            ("detail.name", "沈青禾（已校对）"),
            ("detail.company", "霁川航线科技（校对）有限公司"),
            ("detail.jobTitle", "服务质量分析师"),
            ("detail.mobile.0", "13712345678"),
            ("detail.mobile.1", "13987654321"),
            ("detail.mobile.2", "13655554444"),
            ("detail.phone.0", "0571-87654321"),
            ("detail.fax.0", "0571-87654322"),
            ("detail.email.0", "shen.qinghe@example.net"),
            ("detail.email.1", "qinghe.work@example.org"),
            ("detail.address", "浙江省杭州市西湖区云栖路 28 号"),
            ("detail.notes", "B22 人工备注")
        ]
        for (identifier, value) in expected {
            scrollTo(identifier)
            XCTAssertTrue(waitFor(identifier), "缺少 \(identifier)")
            XCTAssertTrue(element(identifier).label.contains(value), "\(identifier) 未保留实际值 \(value)")
        }
        scrollTo("detail.website")
        XCTAssertTrue(element("detail.website").label.contains("—"), "空 Website 被误填")
        XCTAssertFalse(element("detail.mobile.3").exists)
        XCTAssertFalse(element("detail.email.2").exists)
    }

    private func verifyBothImages() {
        let picker = element("detail.imagePicker")
        for _ in 0..<8 {
            if picker.exists && picker.isHittable { break }
            app.swipeDown()
        }
        XCTAssertTrue(waitFor("detail.imagePicker"))
        let original = picker.buttons.element(boundBy: 0)
        let processed = picker.buttons.element(boundBy: 1)
        XCTAssertTrue(original.waitForExistence(timeout: 10), "缺少原图切换")
        XCTAssertTrue(processed.waitForExistence(timeout: 10), "缺少处理图切换")
        original.tap()
        XCTAssertTrue(waitFor("detail.originalImage"))
        attachScreenshot("t10-original")
        processed.tap()
        XCTAssertTrue(waitFor("detail.processedImage"))
        attachScreenshot("t10-processed")
    }

    private func assertField(_ identifier: String, equals expected: String) {
        scrollTo(identifier)
        let field = element(identifier)
        XCTAssertTrue(field.waitForExistence(timeout: 15), "缺少 \(identifier)")
        XCTAssertEqual(field.value as? String, expected)
    }
}
