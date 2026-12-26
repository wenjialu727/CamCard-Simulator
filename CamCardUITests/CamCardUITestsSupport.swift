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

    // Compact forms can keep a newly inserted row under the software keyboard.
    // Drag inside the visible form, avoiding the keyboard and navigation bar.
    private func focusForTyping(_ field: XCUIElement, identifier: String, replacing: Bool = false) {
        let screen = app.frame
        guard screen.height <= 700, identifier.hasPrefix("manual.") else {
            field.tap()
            return
        }
        let keyboard = app.keyboards.firstMatch
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<5 {
            let top = screen.minY + 108
            let bottom = (keyboard.exists ? min(screen.maxY, keyboard.frame.minY) : screen.maxY) - 12
            let rect = field.frame
            if rect.isEmpty || bottom - top < 100 { break }
            let delta = rect.midY > bottom - 20 ? rect.midY - bottom + 64
                : (rect.midY < top + 20 ? rect.midY - top - 64 : 0)
            if delta == 0 { break }
            let distance = min(abs(delta), min(125, bottom - top - 30))
            let y = (delta > 0 ? bottom - 10 : top + 10) - screen.minY
            let start = origin.withOffset(CGVector(dx: screen.width * 0.74, dy: y))
            let end = start.withOffset(CGVector(dx: 0, dy: delta > 0 ? -distance : distance))
            start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        if replacing && field.isHittable {
            // The midpoint on SE can land inside a long company name.
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.50)).tap()
        } else {
            field.tap()
        }
    }

    private func typingTarget(_ identifier: String) -> XCUIElement {
        let field = element(identifier)
        if identifier.hasPrefix("manual."), app.frame.height <= 700, !field.exists {
            // A lazy form may not yet expose later rows. Drag above any visible keyboard.
            let screen = app.frame
            let anchor = app.coordinate(withNormalizedOffset: .zero)
            for _ in 0..<6 {
                if field.exists { break }
                let kb = app.keyboards.firstMatch
                let bottom = (kb.exists ? kb.frame.minY : screen.maxY) - screen.minY
                let start = anchor.withOffset(CGVector(dx: screen.width * 0.78, dy: bottom - 30))
                let end = anchor.withOffset(CGVector(dx: screen.width * 0.78, dy: 140))
                start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
            }
        }
        XCTAssertTrue(field.waitForExistence(timeout: 15), "未出现 \(identifier)")
        return field
    }

    func type(_ text: String, into identifier: String) {
        let field = typingTarget(identifier)
        focusForTyping(field, identifier: identifier)
        field.typeText(text)
    }

    func replaceText(_ text: String, in identifier: String) {
        let field = typingTarget(identifier)
        // 先点击取得键盘焦点，再整段删除；末尾断言防止追加造成静默重复。
        focusForTyping(field, identifier: identifier, replacing: true)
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
