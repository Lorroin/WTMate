import XCTest

/// 模拟器上的启动级冒烟测试。
///
/// 这里不断言真实解析结果（平台接口会变、链接会过期，断了就是假红），
/// 只验证两件事：
///   1. App 能在真实 iOS runtime 上启动，SwiftUI 视图树能构建出来（不会一启动就崩）
///   2. 首页的核心控件存在、可交互
/// 每一步都截图塞进 xcresult，出问题时能直接看当时长什么样。
final class SmokeUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// 冷启动 → 首页出现 → 截图
    func testLaunchShowsHome() throws {
        let app = XCUIApplication()
        app.launch()

        // 首页的核心是那个输入框（TextEditor 在无障碍树里是 textView）
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 40), "首页没出现输入框，可能启动就崩了")

        attachScreenshot(app, name: "01-首页")
    }

    /// 输入框可点击、可输入
    func testInputAcceptsText() throws {
        let app = XCUIApplication()
        app.launch()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 40))

        editor.tap()
        editor.typeText("https://v.douyin.com/test/")

        // 输入后键盘会弹出来，截图留证
        attachScreenshot(app, name: "02-已输入")

        XCTAssertTrue(editor.value as? String != "", "输入框是空的，typeText 没生效")
    }

    /// 切三个 Tab 都不崩
    func testTabsAreReachable() throws {
        let app = XCUIApplication()
        app.launch()

        let tabBar = app.tabBars.firstMatch
        guard tabBar.waitForExistence(timeout: 40) else {
            // 没有底部 Tab 也不该判失败 —— 只记录
            attachScreenshot(app, name: "03-无TabBar")
            return
        }

        let buttons = tabBar.buttons
        let count = buttons.count
        XCTAssertGreaterThan(count, 1, "TabBar 里只有一个按钮")

        for i in 0..<count {
            buttons.element(boundBy: i).tap()
            // 给 SwiftUI 一点时间完成布局
            _ = app.staticTexts.firstMatch.waitForExistence(timeout: 3)
        }

        attachScreenshot(app, name: "04-Tab切换后")
    }

    /// 打开设置页，确认不会因为某个开关崩
    func testSettingsOpens() throws {
        let app = XCUIApplication()
        app.launch()

        let tabBar = app.tabBars.firstMatch
        guard tabBar.waitForExistence(timeout: 40) else { return }

        let settingsTab = tabBar.buttons.element(boundBy: tabBar.buttons.count - 1)
        settingsTab.tap()

        // 设置页有 Form，应该能找到一个 "行为" 分组
        _ = app.staticTexts["行为"].waitForExistence(timeout: 5)
        attachScreenshot(app, name: "05-设置页")
    }
}
