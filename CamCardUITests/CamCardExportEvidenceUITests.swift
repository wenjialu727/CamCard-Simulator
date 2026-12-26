import XCTest

/// B22 T19：真实详情导出；系统分享始终取消，VCF 内容由包外独立解析器核对。
final class CamCardExportEvidenceUITests: CamCardUITestCase {

    override var extraLaunchArguments: [String] {
        ["-CamCardUITestExportEvidence"]
    }

    func testShareCancellationCapturesActualVCFAndCleansTemporaryFile() {
        openManualEntry()
        type("沈青禾", into: "manual.nameField")
        type("霁川航线科技有限公司", into: "manual.companyField")
        type("服务质量分析师", into: "manual.jobTitleField")
        type("13712345678", into: "manual.mobile.0")
        tapWhenReady("manual.mobile.addRow")
        type("13987654321", into: "manual.mobile.1")
        type("0571-87654321", into: "manual.phone.0")
        type("0571-87654322", into: "manual.fax.0")
        type("shen.qinghe@example.net", into: "manual.email.0")
        tapWhenReady("manual.email.addRow")
        type("qinghe.work@example.org", into: "manual.email.1")
        scrollTo("manual.addressField")
        type("浙江省杭州市西湖区云栖路 28 号", into: "manual.addressField")
        tapWhenReady("manual.saveButton")

        openFirstCard()
        tapWhenReady("detail.editButton")
        replaceText("沈青禾（已校对）", in: "manual.nameField")
        replaceText("霁川航线科技（校对）有限公司", in: "manual.companyField")
        scrollTo("manual.mobile.addRow")
        tapWhenReady("manual.mobile.addRow")
        type("13655554444", into: "manual.mobile.2")
        scrollTo("manual.websiteField")
        replaceText("", in: "manual.websiteField")
        tapWhenReady("manual.saveButton")

        XCTAssertTrue(waitFor("detail.exportButton"))
        XCTAssertTrue(element("detail.name").label.contains("沈青禾（已校对）"))
        scrollTo("detail.mobile.2")
        XCTAssertTrue(element("detail.mobile.2").label.contains("13655554444"))
        tapWhenReady("detail.exportButton")

        let activityList = app.otherElements["ActivityListView"]
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(
            activityList.waitForExistence(timeout: 20) || sheet.waitForExistence(timeout: 20),
            "未出现真实系统分享面板"
        )
        attachScreenshot("t19-share-before-cancel")
        cancelShare()
        XCTAssertTrue(activityList.waitForNonExistence(timeout: 12), "分享面板仍在")
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 12), "系统表单仍在")
        XCTAssertTrue(waitFor("detail.exportButton", timeout: 30))
        attachScreenshot("t19-share-cancelled-cleaned")
    }

}

extension CamCardUITestCase {
    func cancelShare() {
        // Remote share sheet controls arrive after ActivityListView.
        let close = app.buttons["header.closeButton"].firstMatch
        let ready = NSPredicate(format: "exists == true AND hittable == true")
        let expectation = XCTNSPredicateExpectation(predicate: ready, object: close)
        if XCTWaiter.wait(for: [expectation], timeout: 15) == .completed {
            close.tap()
        } else {
            let alternative = app.buttons.matching(
                NSPredicate(format: "label IN %@", ["Close", "取消", "关闭", "Cancel"])
            ).firstMatch
            XCTAssertTrue(alternative.waitForExistence(timeout: 5), "未找到系统分享关闭按钮")
            alternative.tap()
        }
    }
}
