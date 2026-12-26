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

}

fileprivate extension CamCardUITestCase {
    func openSystemPhotoPicker() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addPhoto")
        let thumbnail = app.cells.images.firstMatch
        XCTAssertTrue(
            thumbnail.waitForExistence(timeout: 30) || systemCancelButton.waitForExistence(timeout: 5),
            "真实 PhotosPicker 未出现"
        )
        attachScreenshot("t05-system-picker")
    }

    func selectFirstPhoto() {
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

    var systemCancelButton: XCUIElement {
        let predicate = NSPredicate(
            format: "(label == 'Cancel' OR label == '取消') AND identifier != 'capture.cancelButton'"
        )
        return app.buttons.matching(predicate).firstMatch
    }

    func cancelSystemPhotoPicker() {
        XCTAssertTrue(systemCancelButton.waitForExistence(timeout: 15), "PhotosPicker 没有取消按钮")
        systemCancelButton.tap()
    }
}

/// E2E-01 独立运行。系统相册是唯一图片入口，使用生产 Vision，不带 OCR 桩或故障开关。
final class CamCardJourneyUITests: CamCardUITestCase {
    override var extraLaunchArguments: [String] {
        ["-CamCardUITestEvidence", "-CamCardUITestExportEvidence"]
    }

    func testSystemPhotoThroughVisionToExportAndRemoval() {
        runJourney(keepEntireImage: false)
    }

    func testWholePhotoThroughVisionToExportAndRemoval() {
        runJourney(keepEntireImage: true)
    }

    private func runJourney(keepEntireImage: Bool) {
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertEqual(app.cells.count, 0)
        attachScreenshot("flow-01-empty")
        tapWhenReady("library.addButton")
        XCTAssertTrue(waitFor("library.addPhoto"))
        attachScreenshot("flow-02-menu")
        tapWhenReady("library.addPhoto")
        XCTAssertTrue(app.cells.images.firstMatch.waitForExistence(timeout: 30)
            || systemCancelButton.waitForExistence(timeout: 5))
        attachScreenshot("flow-03-picker")
        selectFirstPhoto()
        XCTAssertTrue(waitFor("capture.confirmButton", timeout: 60))
        attachScreenshot("flow-03-confirm")
        tapWhenReady("capture.confirmButton")
        XCTAssertTrue(waitFor("rectify.fullFrameButton", timeout: 90))
        attachScreenshot("flow-04-boundary")
        if keepEntireImage {
            tapWhenReady("rectify.fullFrameButton")
        } else {
            confirmDetectedOrFallback()
        }
        XCTAssertTrue(waitFor("rectify.startOCRButton", timeout: 90))
        attachScreenshot("flow-04-rectified")
        tapWhenReady("rectify.startOCRButton")
        XCTAssertTrue(waitFor("ocr.extractButton", timeout: 120))
        attachScreenshot("flow-05-vision")
        tapVisibleNext("ocr.extractButton")
        XCTAssertTrue(waitFor("extraction.proceedButton", timeout: 60))
        attachScreenshot("flow-06-structured")
        tapVisibleNext("extraction.proceedButton")
        XCTAssertTrue(waitFor("verification.saveButton", timeout: 60))
        let corrected = "沈青禾（已核对）"
        replaceText(corrected, in: "verification.field.name.value")
        attachScreenshot("flow-07-edit")
        scrollTo("verification.field.notes.value")
        type("系统选图验证", into: "verification.field.notes.value")
        attachScreenshot("flow-08-before-save")
        tapWhenReady("verification.saveButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 120))
        XCTAssertEqual(app.cells.count, 1)
        XCTAssertTrue(libraryCell(containing: corrected).waitForExistence(timeout: 12))
        attachScreenshot("flow-09-library")
        openLibraryCard(containing: corrected)
        assertBothImagesSwitchable(screenshotPrefix: "flow-10-images")
        backToLibrary()
        search("青禾")
        XCTAssertTrue(libraryCell(containing: corrected).waitForExistence(timeout: 12))
        XCTAssertEqual(app.cells.count, 1)
        attachScreenshot("flow-11-search")
        openLibraryCard(containing: corrected)
        scrollTo("detail.tagField")
        type("复核", into: "detail.tagField")
        XCTAssertEqual(element("detail.tagField").value as? String, "复核")
        attachScreenshot("flow-12-input")
        tapWhenReady("detail.addTagButton")
        // Detail reloads a lazy List after mutation. Look for the row on the reloaded page.
        scrollTo("detail.tag.复核")
        XCTAssertTrue(waitFor("detail.tag.复核"))
        attachScreenshot("flow-12-tag")
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15))
        let stopped = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        stopped.name = "flow-13-terminated"
        stopped.lifetime = .keepAlways
        add(stopped)
        app.launchArguments += ["-CamCardUITestSnapshotOnLaunch", "reopened"]
        app.launch()
        XCTAssertTrue(waitFor("library.addButton"))
        XCTAssertEqual(app.cells.count, 1)
        attachScreenshot("flow-14-reopened")
        openLibraryCard(containing: corrected)
        assertBothImagesSwitchable(screenshotPrefix: "flow-15-images")
        assertDetail("detail.notes", contains: "系统选图验证")
        scrollTo("detail.tag.复核")
        XCTAssertTrue(waitFor("detail.tag.复核"))
        attachScreenshot("flow-15-detail")
        tapWhenReady("detail.exportButton")
        let activity = app.otherElements["ActivityListView"]
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(activity.waitForExistence(timeout: 20) || sheet.waitForExistence(timeout: 20))
        attachScreenshot("flow-16-share")
        cancelShare()
        XCTAssertTrue(activity.waitForNonExistence(timeout: 12))
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 12))
        tapWhenReady("detail.deleteButton")
        tapWhenReady("detail.confirmDeleteButton")
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        relaunch(withExtraLaunchArguments: extraLaunchArguments + ["-CamCardUITestSnapshotOnLaunch", "deleted"])
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertEqual(app.cells.count, 0)
        attachScreenshot("flow-17-removed")
    }
}
