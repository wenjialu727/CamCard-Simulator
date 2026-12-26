import XCTest

/// B25 组 A：T11 / T12 / T13 / T18 与 T20-f、T20-k。
/// 受控 OCR 只替换引擎输出；解析、校对、保存、读回、重启与详情均为生产路径。
final class CamCardB25ScanCorrectionUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        ["-CamCardUITestFixtureCard", "-CamCardUITestControlledOCR", "-CamCardUITestEvidence"]
    }

    // MARK: - 返回上一步不等于放弃

    func testBackToPreviousStepKeepsSessionThenAbandonCleansUp() {
        createManualCard(name: "无关手录卡", company: "对照组公司")
        XCTAssertEqual(app.cells.count, 1)

        proceedToVerificationThroughControlledScan()
        replaceText("沈青禾（返回测试）", in: "verification.field.name.value")
        attachScreenshot("b25-a1-edited")

        tapWhenReady("verification.backBottomButton")
        XCTAssertTrue(waitFor("extraction.proceedButton", timeout: 60), "返回上一步后应回到抽取页")
        attachScreenshot("b25-a1-back-to-extraction")

        // 返回上一步不是放弃：会话文件仍在，可再次进入校对。
        tapVisibleNext("extraction.proceedButton")
        XCTAssertTrue(waitFor("verification.saveButton", timeout: 120), "未能再次进入校对页")
        attachScreenshot("b25-a1-reentered-verification")

        scrollTo("verification.abandonButton")
        tapWhenReady("verification.abandonButton")
        let confirmAbandon = app.buttons["放弃"]
        XCTAssertTrue(confirmAbandon.waitForExistence(timeout: 10), "未出现放弃确认")
        confirmAbandon.tap()
        XCTAssertTrue(waitFor("extraction.proceedButton", timeout: 30), "放弃校对后应回到抽取页")

        scrollTo("extraction.abandonButton")
        tapWhenReady("extraction.abandonButton")
        let confirmAbandonScan = app.buttons["放弃"]
        XCTAssertTrue(confirmAbandonScan.waitForExistence(timeout: 10), "未出现放弃本次扫描确认")
        confirmAbandonScan.tap()

        XCTAssertTrue(waitFor("library.addButton", timeout: 30), "放弃后未回到名片夹")
        XCTAssertEqual(app.cells.count, 1, "放弃扫描后不应新增记录")
        attachScreenshot("b25-a1-library-unchanged")

        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "after-abandon"
        ])
        XCTAssertEqual(app.cells.count, 1, "重启后不应出现被放弃的扫描记录")
        openLibraryCard(containing: "无关手录卡")
        assertDetail("detail.company", contains: "对照组公司")
        attachScreenshot("b25-a1-existing-card-intact")
    }

    // MARK: - 保存只新增一条并能逐值追溯

    func testScanSaveAddsExactlyOneCardWithBothImagesTraceAndRelaunchStable() {
        createManualCard(name: "无关手录卡", company: "对照组公司")

        proceedToVerificationThroughControlledScan()
        replaceText("沈青禾（已校对）", in: "verification.field.name.value")
        replaceText("霁川航线科技（校对）有限公司", in: "verification.field.company.value")
        scrollTo("verification.field.website.value")
        replaceText("", in: "verification.field.website.value")
        scrollTo("verification.field.mobile.newValue")
        type("13655554444", into: "verification.field.mobile.newValue")
        tapWhenReady("verification.field.mobile.append")
        scrollTo("verification.field.notes.value")
        type("B25 人工备注", into: "verification.field.notes.value")
        attachScreenshot("b25-a2-edited")

        tapWhenReady("verification.saveButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 120), "保存后未回到名片夹")
        XCTAssertEqual(app.cells.count, 2, "保存应只新增一条记录")
        attachScreenshot("b25-a2-list")

        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "after-save"
        ])
        XCTAssertEqual(app.cells.count, 2, "重启后条目数应保持")

        openLibraryCard(containing: "已校对")
        assertBothImagesSwitchable(screenshotPrefix: "b25-a2")
        assertSavedScanDetail()
        scrollTo("detail.trace.name")
        assertDetail("detail.trace.name", contains: "原值：沈青禾")
        assertDetail("detail.trace.name", contains: "终值：沈青禾（已校对）")
        scrollTo("detail.traceSavedAt")
        XCTAssertTrue(waitFor("detail.traceSavedAt"), "扫描卡应保留识别留档")
        attachScreenshot("b25-a2-detail")

        for _ in 0..<8 {
            if element("detail.tagField").isHittable { break }
            app.swipeDown()
        }
        scrollTo("detail.tagField")
        type("B25重点", into: "detail.tagField")
        tapWhenReady("detail.addTagButton")
        scrollTo("detail.tag.B25重点")
        XCTAssertTrue(waitFor("detail.tag.B25重点"), "标签未添加")

        backToLibrary()
        search("已校对")
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10), "搜索未命中扫描卡")
        clearSearch()

        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "after-tag"
        ])
        openLibraryCard(containing: "已校对")
        assertBothImagesSwitchable(screenshotPrefix: "b25-a2-relaunch")
        assertSavedScanDetail()
        scrollTo("detail.tag.B25重点")
        XCTAssertTrue(waitFor("detail.tag.B25重点"), "重启后标签丢失")
        attachScreenshot("b25-a2-relaunch-detail")

        backToLibrary()
        openLibraryCard(containing: "无关手录卡")
        XCTAssertFalse(element("detail.imagePicker").exists, "手录卡不应有图像切换")
        XCTAssertFalse(waitFor("detail.traceSavedAt", timeout: 3), "手录卡不应有识别留档")
        assertDetail("detail.source", contains: "手动录入")
        attachScreenshot("b25-a2-manual-no-image")
    }

    // MARK: - 身份与留档在重启后一致

    func testScanRecordKeepsIdentityCreatedAtAndTraceAcrossRelaunch() {
        createManualCard(name: "无关手录卡", company: "对照组公司")

        proceedToVerificationThroughControlledScan()
        replaceText("沈青禾（时间核对）", in: "verification.field.name.value")
        tapWhenReady("verification.saveButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 120))
        XCTAssertEqual(app.cells.count, 2)

        openLibraryCard(containing: "时间核对")
        scrollTo("detail.createdAt")
        XCTAssertTrue(waitFor("detail.createdAt"), "缺少创建时间")
        let createdAt = element("detail.createdAt").label
        assertDetail("detail.source", contains: "扫描")
        scrollTo("detail.trace.name")
        assertDetail("detail.trace.name", contains: "原值：沈青禾")
        assertDetail("detail.trace.name", contains: "终值：沈青禾（时间核对）")
        scrollTo("detail.traceSavedAt")
        XCTAssertTrue(waitFor("detail.traceSavedAt"))
        attachScreenshot("b25-a3-trace-before-relaunch")

        backToLibrary()
        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "relaunch"
        ])
        XCTAssertEqual(app.cells.count, 2, "重启后条目数应保持")
        openLibraryCard(containing: "时间核对")
        scrollTo("detail.createdAt")
        XCTAssertTrue(waitFor("detail.createdAt"))
        XCTAssertEqual(element("detail.createdAt").label, createdAt, "重启后创建时间不一致")
        scrollTo("detail.trace.name")
        assertDetail("detail.trace.name", contains: "终值：沈青禾（时间核对）")
        scrollTo("detail.traceSavedAt")
        XCTAssertTrue(waitFor("detail.traceSavedAt"))
        assertBothImagesSwitchable(screenshotPrefix: "b25-a3-relaunch")
        attachScreenshot("b25-a3-trace-after-relaunch")
    }

    // MARK: - 辅助

    private func assertSavedScanDetail() {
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
            ("detail.notes", "B25 人工备注")
        ]
        for (identifier, value) in expected {
            assertDetail(identifier, contains: value)
        }
        assertDetail("detail.website", contains: "—")
        XCTAssertFalse(element("detail.mobile.3").exists, "不应出现第四条手机")
        XCTAssertFalse(element("detail.email.2").exists, "不应出现第三条邮箱")
    }
}
