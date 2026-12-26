import XCTest

/// B22 T02：真实点击扫描入口，验证无相机恢复与返回后状态保留。
final class CamCardScannerEntryUITests: CamCardUITestCase {

    func testEnterScannerShowsUnavailableRecoveryAndReturnsWithoutLosingCard() {
        createManualCard(name: "入口保留示例", company: "虚构公司")
        tapWhenReady("library.addButton")
        tapWhenReady("library.addScan")

        XCTAssertTrue(waitFor("capture.unavailableView", timeout: 60), "模拟器未进入无相机恢复页")
        XCTAssertTrue(waitFor("capture.usePhotoLibraryButton"), "无相机时缺少相册替代入口")
        attachScreenshot("t02-camera-unavailable")

        tapWhenReady("capture.closeButton")
        XCTAssertTrue(waitFor("library.addButton"))
        XCTAssertEqual(app.cells.count, 1)
        openFirstCard()
        XCTAssertTrue(element("detail.name").label.contains("入口保留示例"))
        attachScreenshot("t02-returned-card-preserved")
    }
}
