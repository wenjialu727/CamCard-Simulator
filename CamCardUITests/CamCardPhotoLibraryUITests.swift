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
            XCTAssertTrue(waitFor("rectify.detectedQuad", timeout: 45))
            tapWhenReady("rectify.confirmButton")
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
        verifySavedJourney(note: "系统选图验证")
    }
}

fileprivate extension CamCardUITestCase {
    func verifySavedJourney(note: String) {
        // Check production recognition BEFORE any correction.
        let originalName = element("verification.field.name.value")
        XCTAssertTrue(originalName.waitForExistence(timeout: 12))
        XCTAssertEqual(originalName.value as? String, "沈青禾")
        let corrected = "沈青禾（已核对）"
        replaceText(corrected, in: "verification.field.name.value")
        attachScreenshot("flow-07-edit")
        scrollTo("verification.field.notes.value")
        type(note, into: "verification.field.notes.value")
        attachScreenshot("flow-08-before-save")
        tapWhenReady("verification.saveButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 120))
        // The toolbar exists during the asynchronous reload. Wait for the saved row before counting.
        XCTAssertTrue(libraryCell(containing: corrected).waitForExistence(timeout: 12))
        XCTAssertEqual(app.cells.count, 1)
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
        XCTAssertTrue(libraryCell(containing: corrected).waitForExistence(timeout: 12))
        XCTAssertEqual(app.cells.count, 1)
        attachScreenshot("flow-14-reopened")
        openLibraryCard(containing: corrected)
        assertBothImagesSwitchable(screenshotPrefix: "flow-15-images")
        assertDetail("detail.notes", contains: note)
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

/// Additional continuity checks. Real system picker + Vision, no injected OCR or seeded records.
final class CamCardContinuityUITests: CamCardUITestCase {
    override var extraLaunchArguments: [String] { ["-CamCardUITestEvidence"] }

    private func scanFromPicker() {
        openSystemPhotoPicker()
        selectFirstPhoto()
        XCTAssertTrue(waitFor("capture.confirmButton", timeout: 60))
        tapWhenReady("capture.confirmButton")
        confirmDetectedOrFallback()
        XCTAssertTrue(waitFor("rectify.startOCRButton", timeout: 90))
        tapWhenReady("rectify.startOCRButton")
        XCTAssertTrue(waitFor("ocr.extractButton", timeout: 120))
        tapVisibleNext("ocr.extractButton")
        XCTAssertTrue(waitFor("extraction.proceedButton", timeout: 60))
        tapVisibleNext("extraction.proceedButton")
        XCTAssertTrue(waitFor("verification.saveButton", timeout: 60))
    }

    func testCancelCorrectionThenFixMissingNameOnSameInput() {
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        scanFromPicker()
        attachScreenshot("t11-original")
        let original = element("verification.field.name.value")
        XCTAssertTrue(original.waitForExistence(timeout: 12))
        XCTAssertEqual(original.value as? String, "沈青禾")
        let flag = element("verification.flag.name.0")
        XCTAssertTrue(flag.waitForExistence(timeout: 12))
        XCTAssertTrue(flag.label.contains("待核对"), flag.label)
        attachScreenshot("t11-name-review")
        replaceText("未保存的更正", in: "verification.field.name.value")
        for prefix in ["verification", "extraction"] {
            scrollTo("\(prefix).abandonButton")
            tapWhenReady("\(prefix).abandonButton")
            let button = app.buttons["放弃"].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            button.tap()
            if prefix == "verification" {
                XCTAssertTrue(waitFor("extraction.proceedButton", timeout: 30))
            }
        }
        XCTAssertTrue(waitFor("library.emptyScanButton", timeout: 30))
        relaunch(withExtraLaunchArguments: extraLaunchArguments + ["-CamCardUITestSnapshotOnLaunch", "cancelled"])
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertEqual(app.cells.count, 0)
        attachScreenshot("t11-cancelled-empty")

        scanFromPicker()
        let name = element("verification.field.name.value")
        XCTAssertTrue(name.waitForExistence(timeout: 12))
        XCTAssertFalse((name.value as? String ?? "").contains("未保存"))
        XCTAssertEqual(name.value as? String, "沈青禾")
        replaceText("", in: "verification.field.name.value")
        replaceText("沈青禾（复核）", in: "verification.field.name.value")
        attachScreenshot("t11-corrected")
        tapWhenReady("verification.saveButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 120))
        XCTAssertEqual(app.cells.count, 1)
        relaunch(withExtraLaunchArguments: extraLaunchArguments + ["-CamCardUITestSnapshotOnLaunch", "corrected"])
        XCTAssertEqual(app.cells.count, 1)
        openLibraryCard(containing: "沈青禾")
        assertDetail("detail.trace.name", contains: "原值：沈青禾")
        assertDetail("detail.trace.name", contains: "终值：沈青禾（复核）")
        attachScreenshot("t11-raw-and-final")
    }

    func testManualTagAndNoteSurviveTerminationTogether() {
        createManualCard(name: "手录重启", company: "霁川示例")
        openFirstCard()
        tapWhenReady("detail.editButton")
        scrollTo("manual.notesField")
        type("备注和标签同时保留", into: "manual.notesField")
        tapWhenReady("manual.saveButton")
        assertDetail("detail.notes", contains: "备注和标签同时保留")
        scrollTo("detail.tagField")
        type("复测", into: "detail.tagField")
        tapWhenReady("detail.addTagButton")
        scrollTo("detail.tag.复测")
        XCTAssertTrue(waitFor("detail.tag.复测"))
        attachScreenshot("t18-tag-before-kill")
        relaunch(withExtraLaunchArguments: extraLaunchArguments + ["-CamCardUITestSnapshotOnLaunch", "manual-tagged"])
        XCTAssertEqual(app.cells.count, 1)
        openLibraryCard(containing: "手录重启")
        assertDetail("detail.company", contains: "霁川示例")
        assertDetail("detail.source", contains: "手动录入")
        assertDetail("detail.notes", contains: "备注和标签同时保留")
        scrollTo("detail.tag.复测")
        XCTAssertTrue(waitFor("detail.tag.复测"))
        XCTAssertFalse(element("detail.imagePicker").exists)
        attachScreenshot("t18-tag-after-relaunch")
    }
}

#if DEBUG && targetEnvironment(simulator) && CAMCARD_CAMERA_TEST
final class CamCardSimulatedCameraTests: CamCardUITestCase {
    override var extraLaunchArguments: [String] { ["-CamCardUITestSimulatedCamera"] }

    private func enter() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addScan")
        XCTAssertTrue(waitFor("lab.simulation"))
    }

    private func assertEmptyAfterExit() {
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        relaunch()
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertEqual(app.cells.count, 0)
    }

    func testAllowRetakeAndRealVision() {
        enter()
        tapWhenReady("lab.allow")
        XCTAssertTrue(waitFor("capture.shutterButton"))
        attachScreenshot("lab-preview")
        tapWhenReady("capture.shutterButton")
        XCTAssertTrue(waitFor("capture.confirmButton"))
        attachScreenshot("lab-captured")
        tapWhenReady("capture.retakeButton")
        XCTAssertTrue(waitFor("capture.shutterButton"))
        tapWhenReady("capture.shutterButton")
        tapWhenReady("capture.confirmButton")
        XCTAssertTrue(waitFor("rectify.detectedQuad", timeout: 90))
        tapWhenReady("rectify.confirmButton")
        XCTAssertTrue(waitFor("rectify.startOCRButton", timeout: 90))
        tapWhenReady("rectify.startOCRButton")
        XCTAssertTrue(waitFor("ocr.extractButton", timeout: 120))
        attachScreenshot("lab-vision")
        tapVisibleNext("ocr.extractButton")
        XCTAssertTrue(waitFor("extraction.proceedButton", timeout: 60))
        tapVisibleNext("extraction.proceedButton")
        XCTAssertTrue(waitFor("verification.saveButton", timeout: 60))
        XCTAssertEqual(element("verification.field.name.value").value as? String, "沈青禾")
        attachScreenshot("lab-verify")
        relaunch()
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertEqual(app.cells.count, 0)
    }

    func testDenyThenSystemPhotoPickerCancel() {
        enter()
        tapWhenReady("lab.deny")
        XCTAssertTrue(waitFor("capture.deniedView"))
        XCTAssertTrue(waitFor("capture.openSettingsButton"))
        attachScreenshot("lab-denied")
        tapWhenReady("capture.usePhotoLibraryButton")
        XCTAssertTrue(systemCancelButton.waitForExistence(timeout: 30))
        attachScreenshot("lab-picker")
        cancelSystemPhotoPicker()
        tapWhenReady("capture.closeButton")
        assertEmptyAfterExit()
    }

    func testInitiallyDeniedRecheckAndCancelPreview() {
        relaunch(withExtraLaunchArguments: extraLaunchArguments + ["-InitiallyDenied"])
        enter()
        XCTAssertTrue(waitFor("capture.deniedView"))
        XCTAssertFalse(element("lab.allow").exists)
        tapWhenReady("lab.return")
        XCTAssertTrue(waitFor("capture.shutterButton"))
        attachScreenshot("lab-restored")
        tapWhenReady("capture.previewCancelButton")
        assertEmptyAfterExit()
    }

    func testAllowCaptureCancel() {
        enter()
        tapWhenReady("lab.allow")
        tapWhenReady("capture.shutterButton")
        XCTAssertTrue(waitFor("capture.confirmButton"))
        attachScreenshot("lab-before-cancel")
        tapWhenReady("capture.cancelButton")
        assertEmptyAfterExit()
    }
}
#endif

/// The fixture substitutes only camera access and the first frame. The picker is system UI.
final class CamCardSupplementTests: CamCardUITestCase {
    override var extraLaunchArguments: [String] {
        ["-CamCardUITestSimulatedCamera", "-CamCardUITestEvidence", "-CamCardUITestExportEvidence"]
    }

    private func enter() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addScan")
        XCTAssertTrue(waitFor("lab.simulation"))
    }

    func testFrameToPersistentCardAndRemoval() {
        enter()
        tapWhenReady("lab.allow")
        XCTAssertTrue(waitFor("capture.shutterButton"))
        attachScreenshot("lab-preview")
        tapWhenReady("capture.shutterButton")
        XCTAssertTrue(waitFor("capture.confirmButton"))
        attachScreenshot("lab-captured")
        tapWhenReady("capture.retakeButton")
        XCTAssertTrue(waitFor("capture.shutterButton"))
        tapWhenReady("capture.shutterButton")
        tapWhenReady("capture.confirmButton")
        XCTAssertTrue(waitFor("rectify.detectedQuad", timeout: 90))
        tapWhenReady("rectify.confirmButton")
        XCTAssertTrue(waitFor("rectify.startOCRButton", timeout: 90))
        tapWhenReady("rectify.startOCRButton")
        XCTAssertTrue(waitFor("ocr.extractButton", timeout: 120))
        attachScreenshot("lab-vision")
        tapVisibleNext("ocr.extractButton")
        XCTAssertTrue(waitFor("extraction.proceedButton", timeout: 60))
        tapVisibleNext("extraction.proceedButton")
        XCTAssertTrue(waitFor("verification.saveButton", timeout: 60))
        XCTAssertEqual(element("verification.field.name.value").value as? String, "沈青禾")
        attachScreenshot("lab-verify")
        verifySavedJourney(note: "合成帧复核")
    }

    func testInterruptionRejectsDelayedFrame() {
        relaunch(withExtraLaunchArguments: extraLaunchArguments + ["-HoldFirstFrame"])
        enter()
        tapWhenReady("lab.allow")
        tapWhenReady("capture.shutterButton")
        XCTAssertTrue(waitFor("lab.inFlight"))
        attachScreenshot("interrupt-before")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 6) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(waitFor("lab.returned"))
        XCTAssertTrue(waitFor("capture.shutterButton"))
        XCTAssertFalse(element("capture.confirmButton").exists)
        attachScreenshot("interrupt-restored")
        tapWhenReady("capture.shutterButton")
        XCTAssertTrue(waitFor("capture.confirmButton"))
        attachScreenshot("interrupt-next")
        tapWhenReady("capture.cancelButton")
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        relaunch()
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertEqual(app.cells.count, 0)
    }

    func testDeniedFullLibraryStillAllowsExplicitSelection() {
        enter()
        XCTAssertTrue(waitFor("lab.deniedLibrary"), "Photos readWrite must be denied by the OS")
        tapWhenReady("lab.deny")
        XCTAssertTrue(waitFor("capture.deniedView"))
        attachScreenshot("limited-denied")
        tapWhenReady("capture.usePhotoLibraryButton")
        XCTAssertTrue(systemCancelButton.waitForExistence(timeout: 30))
        cancelSystemPhotoPicker()
        tapWhenReady("capture.closeButton")
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertEqual(app.cells.count, 0)
        openSystemPhotoPicker()
        selectFirstPhoto()
        XCTAssertTrue(waitFor("capture.confirmButton", timeout: 60))
        tapWhenReady("capture.confirmButton")
        XCTAssertTrue(waitFor("rectify.detectedQuad", timeout: 90))
        attachScreenshot("limited-detected")
        relaunch()
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertEqual(app.cells.count, 0)
    }
}
