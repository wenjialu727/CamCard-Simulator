import XCTest

/// B20 UI 验收公共基类：每个测试使用独立 Debug 隔离库，同一场景内重启复用。
class CamCardUITestCase: XCTestCase {

    private(set) var app: XCUIApplication!
    private var storeName = ""

    /// 子类可追加 Debug 启动参数（例如扫描组的合成夹具）。
    var extraLaunchArguments: [String] {
        []
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false
        storeName = "b20-\(UUID().uuidString)"
        app = XCUIApplication()
        app.launchArguments = ["-CamCardUITestRoot", storeName] + extraLaunchArguments
        app.launch()
    }

    override func tearDownWithError() throws {
        if let app {
            app.terminate()
        }
        app = nil
        try super.tearDownWithError()
    }

    // MARK: - 查询

    func element(_ identifier: String) -> XCUIElement {
        // SwiftUI 的 Menu 会把标识符同时暴露给容器与内部按钮，必须取首个匹配才能点击。
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    func waitFor(_ identifier: String, timeout: TimeInterval = 15) -> Bool {
        element(identifier).waitForExistence(timeout: timeout)
    }

    /// 列表懒加载：目标不在可视区时先向上滚动，避免把「未渲染」误判为「不存在」。
    func scrollTo(_ identifier: String, maxSwipes: Int = 6) {
        for _ in 0..<maxSwipes {
            if element(identifier).exists {
                return
            }
            app.swipeUp()
        }
    }

    func tapWhenReady(_ identifier: String, timeout: TimeInterval = 15) {
        let target = element(identifier)
        XCTAssertTrue(target.waitForExistence(timeout: timeout), "未出现 \(identifier)")
        target.tap()
    }

    func type(_ text: String, into identifier: String) {
        let field = element(identifier)
        XCTAssertTrue(field.waitForExistence(timeout: 15), "未出现 \(identifier)")
        field.tap()
        field.typeText(text)
    }

    func replaceText(_ text: String, in identifier: String) {
        let field = element(identifier)
        XCTAssertTrue(field.waitForExistence(timeout: 15), "未出现 \(identifier)")
        // 先点击取得键盘焦点，再整段删除；末尾断言防止追加造成静默重复。
        field.tap()
        let current = (field.value as? String) ?? ""
        if !current.isEmpty, current != "未识别" {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        }
        field.typeText(text)
        let updated = (field.value as? String) ?? ""
        if text.isEmpty {
            XCTAssertTrue(updated.isEmpty || updated == "未识别", "清空 \(identifier) 后值不符")
        } else {
            XCTAssertEqual(updated, text, "写入 \(identifier) 后值不符")
        }
    }

    func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - 导航

    func openManualEntry() {
        tapWhenReady("library.addButton")
        tapWhenReady("library.addManual")
    }

    func openFirstCard() {
        let row = app.cells.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "列表中没有名片")
        row.tap()
    }

    func backToLibrary() {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists {
            back.tap()
        }
    }

    func search(_ keyword: String) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "未出现搜索栏")
        field.tap()
        field.typeText(keyword)
    }

    func clearSearch() {
        let field = app.searchFields.firstMatch
        guard field.exists, let current = field.value as? String, !current.isEmpty else {
            return
        }
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
    }

    // MARK: - 数据

    @discardableResult
    func createManualCard(
        name: String,
        company: String? = nil,
        jobTitle: String? = nil,
        mobile: String? = nil,
        email: String? = nil
    ) -> String {
        openManualEntry()
        type(name, into: "manual.nameField")
        if let company {
            type(company, into: "manual.companyField")
        }
        if let jobTitle {
            type(jobTitle, into: "manual.jobTitleField")
        }
        if let mobile {
            type(mobile, into: "manual.mobile.0")
        }
        if let email {
            type(email, into: "manual.email.0")
        }
        tapWhenReady("manual.saveButton")
        XCTAssertTrue(waitFor("library.addButton"), "保存后未回到名片夹")
        return name
    }

    func relaunch() {
        app.terminate()
        app.launch()
        XCTAssertTrue(waitFor("library.addButton"), "重启后未回到名片夹")
    }

    func relaunch(withExtraLaunchArguments arguments: [String]) {
        app.terminate()
        app.launchArguments = ["-CamCardUITestRoot", storeName] + arguments
        app.launch()
        XCTAssertTrue(waitFor("library.addButton"), "切换测试输入后未回到名片夹")
    }
}
