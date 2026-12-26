import XCTest

/// B22 T05：独立临时模拟器 + simctl addmedia + 真实 PhotosPicker；禁止图片注入参数。
final class CamCardPhotoLibraryUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        []
    }

    func testSystemPhotosPickerSelectsImportedCardAndEntersProductionRectify() {
        openSystemPhotoPicker()
        selectFirstPhoto()

        XCTAssertTrue(waitFor("capture.confirmButton", timeout: 60), "系统选图后未进入采集确认")
        attachScreenshot("t05-picker-selected-capture")
        tapWhenReady("capture.confirmButton")

        let detected = element("rectify.detectedQuad").waitForExistence(timeout: 60)
        let fallback = element("rectify.notDetectedView").waitForExistence(timeout: 5)
        XCTAssertTrue(detected || fallback, "系统选图未进入生产检测/校正")
        attachScreenshot(detected ? "t05-production-detected" : "t05-production-fallback")
    }

    func testSystemPhotosPickerCancelReturnsWithoutRecord() {
        openSystemPhotoPicker()
        cancelSystemPhotoPicker()

        XCTAssertTrue(waitFor("library.emptyScanButton", timeout: 30), "取消系统选图后未返回名片夹")
        XCTAssertEqual(app.cells.count, 0)
        attachScreenshot("t05-picker-cancelled")
    }

    private func openSystemPhotoPicker() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addPhoto")
        let thumbnail = app.cells.images.firstMatch
        XCTAssertTrue(
            thumbnail.waitForExistence(timeout: 30) || systemCancelButton.waitForExistence(timeout: 5),
            "真实 PhotosPicker 未出现"
        )
        attachScreenshot("t05-system-picker")
    }

    private func selectFirstPhoto() {
        let candidates = [
            app.cells.images.element(boundBy: 0),
            app.scrollViews.images.element(boundBy: 0),
            app.images.element(boundBy: 0)
        ]
        for photo in candidates where photo.exists {
            photo.tap()
            return
        }
        let firstAvailable = candidates.first { $0.waitForExistence(timeout: 10) }
        XCTAssertNotNil(firstAvailable, "隔离相册中没有可选图片；请先执行 simctl addmedia")
        firstAvailable?.tap()
    }

    private var systemCancelButton: XCUIElement {
        let predicate = NSPredicate(
            format: "(label == 'Cancel' OR label == '取消') AND identifier != 'capture.cancelButton'"
        )
        return app.buttons.matching(predicate).firstMatch
    }

    private func cancelSystemPhotoPicker() {
        XCTAssertTrue(systemCancelButton.waitForExistence(timeout: 15), "PhotosPicker 没有取消按钮")
        systemCancelButton.tap()
    }
}
