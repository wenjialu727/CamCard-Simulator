import XCTest

/// B25 组 C：T16 / T17 / T18。两卡同标签、删全局标签保卡、删除扫描卡只清本卡信封。
final class CamCardB25TagDeleteUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        ["-CamCardUITestEvidence"]
    }

    // MARK: - 两卡同标签与筛选

    func testTwoCardsShareTagFilterDeduplicatesAndRemoveKeepsOther() {
        createManualCard(name: "标签甲", company: "甲行")
        createManualCard(name: "标签乙", company: "乙行")
        createManualCard(name: "对照丙", company: "丙行")

        addTag("共享标签", toCardContaining: "标签甲")
        addTag("共享标签", toCardContaining: "标签乙")
        addTag("共享标签", toCardContaining: "标签甲")

        XCTAssertTrue(waitFor("library.addButton"))
        applyTagFilter("共享标签")
        XCTAssertEqual(app.cells.count, 2, "筛选应只显示两张目标卡")
        XCTAssertTrue(libraryCell(containing: "标签甲").exists)
        XCTAssertTrue(libraryCell(containing: "标签乙").exists)
        XCTAssertFalse(libraryCell(containing: "对照丙").exists, "未打标签的对照卡不应出现")
        attachScreenshot("b25-c1-filtered")

        openLibraryCard(containing: "标签甲")
        scrollTo("detail.tag.共享标签")
        XCTAssertEqual(countOfElements(identifier: "detail.tag.共享标签"), 1, "重复添加不应产生重复关联")
        scrollTo("detail.tag.remove.共享标签")
        tapWhenReady("detail.tag.remove.共享标签")
        XCTAssertFalse(element("detail.tag.共享标签").exists, "移除后标签仍在")
        backToLibrary()

        applyTagFilter("共享标签")
        XCTAssertEqual(app.cells.count, 1, "移除一卡关联后筛选应只剩一张")
        XCTAssertTrue(libraryCell(containing: "标签乙").exists)
        openLibraryCard(containing: "标签乙")
        scrollTo("detail.tag.共享标签")
        XCTAssertTrue(waitFor("detail.tag.共享标签"), "另一卡关联不应受影响")
        attachScreenshot("b25-c1-other-card-kept")
        backToLibrary()
    }

    // MARK: - 删除全局标签保卡保备注

    func testDeleteGlobalTagKeepsCardsAndNotes() {
        createManualCard(name: "保留甲", company: "甲行")
        createManualCard(name: "保留乙", company: "乙行")
        addTag("待删标签", toCardContaining: "保留甲")
        addTag("待删标签", toCardContaining: "保留乙")

        openLibraryCard(containing: "保留甲")
        tapWhenReady("detail.editButton")
        scrollTo("manual.notesField")
        type("标签备注保留", into: "manual.notesField")
        tapWhenReady("manual.saveButton")
        XCTAssertTrue(waitFor("detail.notes"))
        backToLibrary()

        tapWhenReady("library.tagFilterButton")
        tapWhenReady("library.manageTags")
        let deleteTag = app.buttons.matching(NSPredicate(format: "label == %@", "删除标签 待删标签")).firstMatch
        XCTAssertTrue(deleteTag.waitForExistence(timeout: 15))
        deleteTag.tap()
        tapWhenReady("tags.confirmDeleteButton")
        XCTAssertTrue(waitFor("tags.emptyState", timeout: 20), "删除全部标签后应显示空态")
        tapWhenReady("tags.doneButton")

        XCTAssertEqual(app.cells.count, 2, "删除标签不应删除名片")
        attachScreenshot("b25-c2-cards-kept")

        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "after-tag-delete"
        ])
        XCTAssertEqual(app.cells.count, 2, "重启后名片应仍在")
        openLibraryCard(containing: "保留甲")
        assertDetail("detail.notes", contains: "标签备注保留")
        scrollTo("detail.tags")
        XCTAssertTrue(waitFor("detail.tags"), "标签应已清空")
        XCTAssertFalse(element("detail.tag.待删标签").exists)
        attachScreenshot("b25-c2-after-delete")
    }

    // MARK: - 删除扫描卡只清本卡

    func testDeleteScannedCardRemovesOnlyItsEnvelope() {
        createManualCard(name: "保留手录卡", company: "保留公司")
        openLibraryCard(containing: "保留手录卡")
        tapWhenReady("detail.editButton")
        scrollTo("manual.notesField")
        type("保留备注", into: "manual.notesField")
        tapWhenReady("manual.saveButton")
        XCTAssertTrue(waitFor("detail.notes"))
        backToLibrary()

        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestFixtureCard",
            "-CamCardUITestControlledOCR",
            "-CamCardUITestSnapshotOnLaunch",
            "before-delete"
        ])
        proceedToVerificationThroughControlledScan()
        replaceText("沈青禾（删除目标）", in: "verification.field.name.value")
        tapWhenReady("verification.saveButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 120))
        XCTAssertEqual(app.cells.count, 2)

        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "after-save"
        ])
        XCTAssertEqual(app.cells.count, 2)

        openLibraryCard(containing: "删除目标")
        tapWhenReady("detail.deleteButton")
        let cancelDelete = app.sheets.buttons["取消"]
        if cancelDelete.waitForExistence(timeout: 10) {
            cancelDelete.tap()
        } else {
            XCTAssertTrue(app.buttons["取消"].waitForExistence(timeout: 10), "未出现取消按钮")
            app.buttons["取消"].tap()
        }
        XCTAssertTrue(waitFor("detail.deleteButton"), "取消删除后应留在详情")
        assertDetail("detail.name", contains: "删除目标")
        attachScreenshot("b25-c3-delete-cancelled")

        tapWhenReady("detail.deleteButton")
        tapWhenReady("detail.confirmDeleteButton")
        XCTAssertTrue(waitFor("library.addButton", timeout: 30))
        XCTAssertEqual(app.cells.count, 1, "只应删除目标扫描卡")
        XCTAssertTrue(libraryCell(containing: "保留手录卡").exists, "其他卡不应受影响")

        search("删除目标")
        XCTAssertTrue(waitFor("library.noResultsView", timeout: 10), "删除后搜索仍命中")
        clearSearch()
        attachScreenshot("b25-c3-deleted-list")

        relaunch(withExtraLaunchArguments: [
            "-CamCardUITestEvidence",
            "-CamCardUITestSnapshotOnLaunch",
            "after-delete"
        ])
        XCTAssertEqual(app.cells.count, 1, "删除后重启不应复活")
        XCTAssertFalse(libraryCell(containing: "删除目标").exists)
        openLibraryCard(containing: "保留手录卡")
        assertDetail("detail.notes", contains: "保留备注")
        attachScreenshot("b25-c3-other-card-intact")
    }

    // MARK: - 辅助

    private func addTag(_ tag: String, toCardContaining text: String) {
        openLibraryCard(containing: text)
        scrollTo("detail.tagField")
        type(tag, into: "detail.tagField")
        tapWhenReady("detail.addTagButton")
        scrollTo("detail.tag.\(tag)")
        XCTAssertTrue(waitFor("detail.tag.\(tag)"), "标签未添加：\(text)")
        backToLibrary()
    }

    private func applyTagFilter(_ tag: String) {
        tapWhenReady("library.tagFilterButton")
        tapWhenReady("library.tagFilter.\(tag)")
        XCTAssertTrue(waitFor("library.addButton"))
    }
}
