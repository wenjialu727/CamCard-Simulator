import XCTest

/// B20 必跑组：真实界面 + 生产存储 + Debug 隔离库。
final class CamCardRequiredUITests: CamCardUITestCase {

    // MARK: - 空库与入口

    func testEmptyLibraryShowsScanEntryAndPlusMenu() {
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertTrue(waitFor("library.addButton"))
        attachScreenshot("empty-library")

        tapWhenReady("library.addButton")
        XCTAssertTrue(waitFor("library.addManual"))
        XCTAssertTrue(waitFor("library.addScan"))
        XCTAssertTrue(waitFor("library.addPhoto"))
        attachScreenshot("plus-menu")
        app.tap()
    }

    // MARK: - 手录取消与空白拒存

    func testManualCancelDoesNotCreateRecord() {
        openManualEntry()
        type("取消示例", into: "manual.nameField")
        tapWhenReady("manual.cancelButton")

        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertEqual(app.cells.count, 0)
        attachScreenshot("cancel-empty")
    }

    func testBlankManualSaveIsRejected() {
        openManualEntry()
        tapWhenReady("manual.saveButton")

        XCTAssertTrue(waitFor("manual.errorMessage"))
        attachScreenshot("blank-rejected")
        tapWhenReady("manual.cancelButton")
        XCTAssertEqual(app.cells.count, 0)
    }

    // MARK: - 多值与网址空

    func testMultiValueManualEntrySavesAndShowsEmptyWebsite() {
        openManualEntry()
        type("林晓舟", into: "manual.nameField")
        type("晨光文具设计有限公司", into: "manual.companyField")
        type("产品设计师", into: "manual.jobTitleField")

        type("13800001111", into: "manual.mobile.0")
        tapWhenReady("manual.mobile.addRow")
        type("13900002222", into: "manual.mobile.1")

        type("021-55556666", into: "manual.phone.0")
        type("021-55556667", into: "manual.fax.0")

        type("lin@example.com", into: "manual.email.0")
        tapWhenReady("manual.email.addRow")
        type("lin.work@example.com", into: "manual.email.1")

        tapWhenReady("manual.saveButton")
        XCTAssertTrue(waitFor("library.addButton"))
        XCTAssertEqual(app.cells.count, 1)
        attachScreenshot("saved-list")

        openFirstCard()
        if app.frame.height <= 700 { scrollTo("detail.mobile.0") }
        XCTAssertTrue(waitFor("detail.mobile.0"))
        if app.frame.height <= 700 { scrollTo("detail.mobile.1") }
        XCTAssertTrue(waitFor("detail.mobile.1"))
        if app.frame.height <= 700 { scrollTo("detail.phone.0") }
        XCTAssertTrue(waitFor("detail.phone.0"))
        if app.frame.height <= 700 { scrollTo("detail.fax.0") }
        XCTAssertTrue(waitFor("detail.fax.0"))
        if app.frame.height <= 700 { scrollTo("detail.email.0") }
        XCTAssertTrue(waitFor("detail.email.0"))
        if app.frame.height <= 700 { scrollTo("detail.email.1") }
        XCTAssertTrue(waitFor("detail.email.1"))
        if app.frame.height <= 700 { scrollTo("detail.website") }
        XCTAssertTrue(waitFor("detail.website"))
        attachScreenshot("detail-multi")
    }

    // MARK: - 详情、编辑与重启

    func testDetailEditAndRelaunchPersist() {
        createManualCard(name: "周文", company: "旧公司", jobTitle: "顾问", mobile: "13800003333")

        openFirstCard()
        XCTAssertTrue(waitFor("detail.name"))
        XCTAssertTrue(waitFor("detail.company"))
        attachScreenshot("detail-before-edit")

        tapWhenReady("detail.editButton")
        replaceText("新公司", in: "manual.companyField")
        tapWhenReady("manual.saveButton")
        XCTAssertTrue(waitFor("detail.company"))
        attachScreenshot("detail-after-edit")

        relaunch()
        openFirstCard()
        XCTAssertTrue(waitFor("detail.company"))
        attachScreenshot("detail-after-relaunch")
    }

    // MARK: - 标签与备注

    func testTagFilterNotesAndRemoveTag() {
        createManualCard(name: "标签示例", company: "示例公司")

        openFirstCard()
        tapWhenReady("detail.editButton")
        scrollTo("manual.notesField")
        type("固定备注", into: "manual.notesField")
        tapWhenReady("manual.saveButton")
        scrollTo("detail.notes")
        XCTAssertTrue(waitFor("detail.notes"))

        scrollTo("detail.tagField")
        tapWhenReady("detail.tagField")
        type("重点客户", into: "detail.tagField")
        tapWhenReady("detail.addTagButton")
        scrollTo("detail.tag.重点客户")
        XCTAssertTrue(waitFor("detail.tag.重点客户"))
        attachScreenshot("tag-added")

        backToLibrary()
        tapWhenReady("library.tagFilterButton")
        tapWhenReady("library.tagFilter.重点客户")
        XCTAssertEqual(app.cells.count, 1)
        attachScreenshot("tag-filtered")

        openFirstCard()
        scrollTo("detail.tag.remove.重点客户")
        tapWhenReady("detail.tag.remove.重点客户")
        XCTAssertFalse(element("detail.tag.重点客户").exists)

        relaunch()
        openFirstCard()
        scrollTo("detail.notes")
        XCTAssertTrue(waitFor("detail.notes"))
        XCTAssertFalse(element("detail.tag.重点客户").exists)
        attachScreenshot("tag-removed-after-relaunch")
    }

    // MARK: - 搜索

    func testFiveSearchKindsAndNoResults() {
        createManualCard(name: "甲一", company: "晨光科技", jobTitle: "设计师", mobile: "13800004444", email: "jia@example.com")
        createManualCard(name: "乙二", company: "远山贸易", jobTitle: "经理", mobile: "13900005555", email: "yi@example.com")
        createManualCard(name: "丙三", company: "星河物流", jobTitle: "主管", mobile: "13700006666", email: "bing@example.com")
        createManualCard(name: "丁四", company: "青禾咨询", jobTitle: "顾问", mobile: "13600007777", email: "ding@example.com")
        createManualCard(name: "戊五", company: "白露设计", jobTitle: "总监", mobile: "13500008888", email: "wu@example.com")

        for keyword in ["甲一", "晨光科技", "设计师", "13800004444", "jia@example.com"] {
            search(keyword)
            XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10), "搜索 \(keyword) 未命中")
            attachScreenshot("search-\(keyword)")
            clearSearch()
        }

        search("不存在的关键词")
        XCTAssertTrue(waitFor("library.noResultsView"))
        attachScreenshot("search-no-results")
    }

    // MARK: - VCF 面板

    func testExportPanelAppearsAndCancels() {
        createManualCard(name: "导出示例", company: "示例公司", mobile: "13800009999")
        openFirstCard()
        tapWhenReady("detail.exportButton")

        let activityList = app.otherElements["ActivityListView"]
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(
            activityList.waitForExistence(timeout: 15) || sheet.waitForExistence(timeout: 15),
            "未出现分享面板"
        )
        attachScreenshot("vcf-panel")

        if app.buttons["Close"].exists {
            app.buttons["Close"].tap()
        } else if app.buttons["取消"].exists {
            app.buttons["取消"].tap()
        } else {
            app.swipeDown()
        }
        XCTAssertTrue(waitFor("detail.exportButton"))
    }

    // MARK: - 删除

    func testDeleteCancelThenConfirmAndRelaunchDoesNotResurrect() {
        createManualCard(name: "删除示例", company: "示例公司")
        openFirstCard()

        tapWhenReady("detail.deleteButton")
        let sheetCancel = app.sheets.buttons["取消"]
        let plainCancel = app.buttons["取消"]
        if sheetCancel.waitForExistence(timeout: 10) {
            sheetCancel.tap()
        } else {
            XCTAssertTrue(plainCancel.waitForExistence(timeout: 10), "未出现取消按钮")
            plainCancel.tap()
        }
        XCTAssertTrue(waitFor("detail.deleteButton"))

        tapWhenReady("detail.deleteButton")
        tapWhenReady("detail.confirmDeleteButton")
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertEqual(app.cells.count, 0)
        attachScreenshot("deleted-list")

        relaunch()
        XCTAssertTrue(waitFor("library.emptyScanButton"))
        XCTAssertEqual(app.cells.count, 0)
    }
}
