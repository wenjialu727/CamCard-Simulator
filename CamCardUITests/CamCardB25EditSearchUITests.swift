import XCTest

/// B25 组 B：T13 / T14 / T15 / T18 与 T20-h2、T20-j。
final class CamCardB25EditSearchUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        ["-CamCardUITestEvidence"]
    }

    // MARK: - 取消零变化

    func testManualEntryAndEditCancelLeaveRecordsUnchanged() {
        createManualCard(name: "取消示例", company: "旧公司", jobTitle: "顾问", mobile: "13800003333")

        openManualEntry()
        type("将被丢弃", into: "manual.nameField")
        type("幽灵公司", into: "manual.companyField")
        tapWhenReady("manual.cancelButton")
        XCTAssertTrue(waitFor("library.addButton"))
        XCTAssertEqual(app.cells.count, 1, "取消手录不应新增记录")

        openLibraryCard(containing: "取消示例")
        tapWhenReady("detail.editButton")
        replaceText("幽灵改名", in: "manual.companyField")
        tapWhenReady("manual.cancelButton")
        XCTAssertTrue(waitFor("detail.company"))
        assertDetail("detail.company", contains: "旧公司")
        attachScreenshot("b25-b1-cancel-kept-values")

        backToLibrary()
        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "after-cancel"
        ])
        XCTAssertEqual(app.cells.count, 1)
        openLibraryCard(containing: "取消示例")
        assertDetail("detail.name", contains: "取消示例")
        assertDetail("detail.company", contains: "旧公司")
        assertDetail("detail.mobile.0", contains: "13800003333")
        attachScreenshot("b25-b1-relaunch-unchanged")
    }

    // MARK: - 编辑后列表、详情与搜索同步

    func testEditNameAndCompanySyncListDetailAndSearch() {
        createManualCard(name: "甲一", company: "晨光科技", jobTitle: "设计师", mobile: "13800004444", email: "jia@example.com")

        openLibraryCard(containing: "甲一")
        tapWhenReady("detail.editButton")
        replaceText("甲一改", in: "manual.nameField")
        replaceText("新光科技", in: "manual.companyField")
        tapWhenReady("manual.saveButton")
        XCTAssertTrue(waitFor("detail.name"))
        assertDetail("detail.name", contains: "甲一改")
        assertDetail("detail.company", contains: "新光科技")
        attachScreenshot("b25-b2-detail-edited")

        backToLibrary()
        XCTAssertTrue(libraryCell(containing: "新光科技").waitForExistence(timeout: 10), "列表未同步公司")
        XCTAssertTrue(libraryCell(containing: "甲一改").exists, "列表未同步姓名")
        attachScreenshot("b25-b2-list-synced")

        search("晨光科技")
        XCTAssertTrue(waitFor("library.noResultsView", timeout: 10), "旧公司关键词仍命中")
        clearSearch()
        search("新光科技")
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10), "新公司关键词未命中")
        clearSearch()
        search("甲一改")
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10), "新姓名未命中")
        clearSearch()

        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "relaunch"
        ])
        XCTAssertTrue(libraryCell(containing: "新光科技").waitForExistence(timeout: 15), "重启后列表未保持")
        openLibraryCard(containing: "甲一改")
        assertDetail("detail.company", contains: "新光科技")
        assertDetail("detail.jobTitle", contains: "设计师")
        assertDetail("detail.mobile.0", contains: "13800004444")
        assertDetail("detail.email.0", contains: "jia@example.com")
        attachScreenshot("b25-b2-relaunch")
    }

    // MARK: - 手录无图空态

    func testManualCardDetailHasNoImageAndNoOcrTrace() {
        createManualCard(name: "无图示例", company: "示例公司", mobile: "13800005555")

        openLibraryCard(containing: "无图示例")
        XCTAssertFalse(element("detail.imagePicker").exists, "手录卡不应有双图切换")
        XCTAssertFalse(element("detail.originalImage").exists, "手录卡不应有原图")
        XCTAssertFalse(element("detail.processedImage").exists, "手录卡不应有处理图")
        XCTAssertFalse(waitFor("detail.traceSavedAt", timeout: 3), "手录卡不应有识别留档")
        assertDetail("detail.source", contains: "手动录入")
        assertDetail("detail.website", contains: "—")
        assertDetail("detail.notes", contains: "—")
        attachScreenshot("b25-b3-manual-detail")
    }

    // MARK: - 链接入口（不实际调起系统应用）

    func testContactLinkEntriesAreVisibleAndTappable() {
        createManualCard(name: "链接示例", company: "示例公司", mobile: "13800006666", email: "link@example.com")

        openLibraryCard(containing: "链接示例")
        tapWhenReady("detail.editButton")
        scrollTo("manual.websiteField")
        type("www.example.com", into: "manual.websiteField")
        tapWhenReady("manual.saveButton")
        XCTAssertTrue(waitFor("detail.website"))

        scrollTo("detail.website")
        XCTAssertTrue(element("detail.website").isHittable, "网址入口不可点")
        assertDetail("detail.mobile.0", contains: "13800006666")
        assertDetail("detail.email.0", contains: "link@example.com")
        XCTAssertTrue(element("detail.mobile.0").isHittable, "手机入口不可点")
        XCTAssertTrue(element("detail.email.0").isHittable, "邮箱入口不可点")
        // 模拟器不实际拨号、发信或联网；真实系统调起与取消留待真机验证。
        attachScreenshot("b25-b4-link-entries")
    }
}
