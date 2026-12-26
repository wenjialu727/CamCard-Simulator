import XCTest

// SwiftUI 数字插值使用系统千位分隔。只接受正确尺寸的整段文本。
private func hasDimensions(_ label: String, _ expected: String) -> Bool {
    guard let part = label.split(separator: "·").last else { return false }
    let actual = part.trimmingCharacters(in: .whitespacesAndNewlines)
    let grouped = expected == "1500×1000" ? "1,500×1,000" : "1,200×700"
    return actual == expected || (expected == "1500×1000" || expected == "1200×700") && actual == grouped
}

/// B25 组 E-1：T20-i。可控屏障释放迟到回调，较新的导入不得被覆盖。
final class CamCardB25LateImportRaceUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        ["-CamCardUITestFixtureCard", "-CamCardUITestHoldLateImport", "-CamCardUITestEvidence"]
    }

    func testLateImportCallbackDoesNotOverwriteNewerImport() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addPhoto")

        XCTAssertTrue(waitFor("capture.debugHarnessState", timeout: 30), "未出现调试面板")
        XCTAssertTrue(
            element("capture.debugHarnessState").label.contains("held=1"),
            "第一次导入未被持有：\(element("capture.debugHarnessState").label)"
        )
        XCTAssertFalse(element("capture.resultMeta").exists, "持有期间不应出现预览")

        // 第二次导入内容明显不同：1500×1000 对 1200×700。
        tapWhenReady("capture.debugImportB")
        XCTAssertTrue(waitFor("capture.resultMeta", timeout: 30))
        XCTAssertTrue(
            hasDimensions(element("capture.resultMeta").label, "1500×1000"),
            "第二次导入尺寸不符：\(element("capture.resultMeta").label)"
        )
        XCTAssertTrue(element("capture.confirmButton").isHittable, "第二次导入后界面不可交互")
        attachScreenshot("b25-e1-second-import")

        // 释放迟到回调：序号已作废，不得覆盖当前预览。
        tapWhenReady("capture.debugReleaseLateImport")
        XCTAssertTrue(
            element("capture.debugHarnessState").label.contains("released=1"),
            "迟到回调未被释放"
        )
        XCTAssertTrue(waitFor("capture.resultMeta"))
        XCTAssertTrue(
            hasDimensions(element("capture.resultMeta").label, "1500×1000"),
            "迟到回调覆盖了较新导入：\(element("capture.resultMeta").label)"
        )
        XCTAssertTrue(element("capture.confirmButton").isHittable, "释放后界面不可交互")
        attachScreenshot("b25-e1-after-release")

        tapWhenReady("capture.cancelButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 30))
        XCTAssertEqual(app.cells.count, 0, "竞态路径不应产生记录")

        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "race"
        ])
        XCTAssertEqual(app.cells.count, 0, "重启后仍不应出现记录")
    }
}

/// B25 组 E-2：T20-d2。所选图片读取失败的等价恢复路径（不代表 Photos 全库权限拒绝）。
final class CamCardB25PhotoReadFailureUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        ["-CamCardUITestFixtureCard", "-CamCardUITestFailPickedImageOnce", "-CamCardUITestEvidence"]
    }

    func testPickedImageReadFailureShowsMessageAndReselectContinues() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addPhoto")

        XCTAssertTrue(waitFor("capture.failureView", timeout: 60), "读取失败未显示恢复页")
        let cause = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "无法读取所选图片")).firstMatch
        XCTAssertTrue(cause.waitForExistence(timeout: 10), "读取失败提示不可读")
        attachScreenshot("b25-e2-read-failure")

        tapWhenReady("capture.debugReselectButton")
        XCTAssertTrue(waitFor("capture.confirmButton", timeout: 60), "重选后未进入确认页")
        XCTAssertTrue(
            hasDimensions(element("capture.resultMeta").label, "1200×700"),
            "重选后尺寸不符：\(element("capture.resultMeta").label)"
        )
        attachScreenshot("b25-e2-reselected")

        tapWhenReady("capture.confirmButton")
        XCTAssertTrue(waitFor("rectify.cancelButton", timeout: 90), "重选后未进入校正页")
        attachScreenshot("b25-e2-rectify")

        tapWhenReady("rectify.cancelButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 30))
        XCTAssertEqual(app.cells.count, 0, "恢复路径取消后不应产生记录")
    }
}
