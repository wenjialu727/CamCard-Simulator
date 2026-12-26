import XCTest

/// B22 T06：独立原图注入验证真实生产检测；与 T05 系统选图分开记录。
final class CamCardRectificationUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        ["-CamCardUITestFixtureCard", "-CamCardUITestFixtureTiltedCard"]
    }

    func testTiltedCardDetectsQuadDragCancelAndConfirmProducesImage() throws {
        confirmFixtureCapture()

        XCTAssertTrue(waitFor("rectify.detectedQuad", timeout: 60), "倾斜卡未被生产检测器检出")
        let handle = element("rectify.corner.0")
        XCTAssertTrue(handle.waitForExistence(timeout: 10))
        let original = try XCTUnwrap(handle.value as? String)
        attachScreenshot("t06-detected-before-drag")

        tapWhenReady("rectify.manualAdjustButton")
        dragTopLeft(handle)
        try waitForCornerValue(handle, notEqualTo: original, message: "拖角后坐标未变化")
        let adjusted = try XCTUnwrap(handle.value as? String)
        attachScreenshot("t06-after-drag")

        tapWhenReady("rectify.cancelAdjustButton")
        try waitForCornerValue(handle, equalTo: original, message: "取消调整未恢复原框")

        tapWhenReady("rectify.manualAdjustButton")
        dragTopLeft(handle)
        try waitForCornerValue(handle, notEqualTo: original, message: "第二次拖角未生效")
        XCTAssertNotEqual(adjusted, original)
        tapWhenReady("rectify.confirmButton")

        XCTAssertTrue(waitFor("rectify.processedPreview", timeout: 90), "确认后未生成处理图")
        XCTAssertTrue(element("rectify.metadata").label.contains("按最终四角校正"))
        attachScreenshot("t06-confirmed-processed-image")
    }

    func testBlankPortraitShowsRealNoTextCanRotateRetryAndCancelWithoutRecord() {
        relaunch(withExtraLaunchArguments: ["-CamCardUITestFixtureCard", "-CamCardUITestFixtureBlankPortrait"])
        confirmFixtureCapture()

        if element("rectify.notDetectedView").waitForExistence(timeout: 45) {
            tapWhenReady("rectify.fullFrameButton")
        } else {
            XCTAssertTrue(waitFor("rectify.confirmButton", timeout: 30))
            tapWhenReady("rectify.confirmButton")
        }
        XCTAssertTrue(waitFor("rectify.startOCRButton", timeout: 90))
        tapWhenReady("rectify.rotateFromReadyButton")
        if element("rectify.notDetectedView").waitForExistence(timeout: 45) {
            tapWhenReady("rectify.fullFrameButton")
        } else {
            XCTAssertTrue(waitFor("rectify.confirmButton", timeout: 30))
            tapWhenReady("rectify.confirmButton")
        }
        XCTAssertTrue(waitFor("rectify.startOCRButton", timeout: 90), "旋转重试后未重新生成处理图")
        attachScreenshot("t07-blank-portrait-rotated")
        tapWhenReady("rectify.startOCRButton")

        XCTAssertTrue(waitFor("ocr.noTextView", timeout: 120), "竖版无文字图未出现真实空态")
        attachScreenshot("t07-blank-portrait-no-text")
        scrollTo("ocr.retryButton")
        tapWhenReady("ocr.retryButton")
        XCTAssertTrue(waitFor("ocr.noTextView", timeout: 120), "旋转/重试后未回到真实空态")

        scrollTo("ocr.finishButton")
        tapWhenReady("ocr.finishButton")
        XCTAssertTrue(waitFor("library.emptyScanButton", timeout: 30))
        XCTAssertEqual(app.cells.count, 0)
        attachScreenshot("t07-blank-cancel-no-record")
    }

    private func confirmFixtureCapture() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addPhoto")
        XCTAssertTrue(waitFor("capture.confirmButton", timeout: 60))
        tapWhenReady("capture.confirmButton")
    }

    private func dragTopLeft(_ handle: XCUIElement) {
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = handle.coordinate(withNormalizedOffset: CGVector(dx: 2.0, dy: 1.5))
        start.press(forDuration: 0.3, thenDragTo: end)
    }

    private func waitForCornerValue(
        _ handle: XCUIElement,
        equalTo expected: String? = nil,
        notEqualTo unexpected: String? = nil,
        message: String
    ) throws {
        let predicate: NSPredicate
        if let expected {
            predicate = NSPredicate(format: "value == %@", expected)
        } else {
            predicate = NSPredicate(format: "value != %@", try XCTUnwrap(unexpected))
        }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: handle)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed, message)
    }
}
