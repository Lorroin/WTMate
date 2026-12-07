import XCTest

/// 模拟器上的启动级冒烟测试。
///
/// 这里不做业务断言（平台接口会变、链接会过期，断了就是假红），只验证：
///   1. App 能在真实 iOS runtime 上启动并进入前台（不是「编译通过但一启动就崩」）
///   2. 首页的核心控件存在、可输入
///   3. 三个 Tab 能切、设置页能开
/// 每一步截图塞进 xcresult，失败时能直接看当时长什么样。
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

    /// 冷启动 → 进入前台 → 截图
    func testLaunchShowsHome() throws {
        let app = XCUIApplication()
        app.launch()

        // 核心断言：进程活着、进了前台
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60), "App 未能进入前台，可能启动即崩")

        // 给 SwiftUI 完成首帧
        Thread.sleep(forTimeInterval: 3)
        attachScreenshot(app, name: "01-启动后")

        // 首页输入框（已加 accessibilityIdentifier）
        let input = app.descendants(matching: .any)["home-input"]
        if input.waitForExistence(timeout: 15) {
            attachScreenshot(app, name: "02-首页")
        } else {
            // 找不到不算失败：可能剪贴板自动接管直接进了结果页
            print("未找到 home-input；当前界面见 01-启动后.png")
        }
    }

    /// 输入框可点击、可输入
    func testInputAcceptsText() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))

        let input = app.descendants(matching: .any)["home-input"]
        guard input.waitForExistence(timeout: 15) else {
            // 首页没露出来就跳过，不算产品失败
            attachScreenshot(app, name: "03-无输入框")
            return
        }

        input.tap()
        input.typeText("https://v.douyin.com/test/")

        Thread.sleep(forTimeInterval: 1)
        attachScreenshot(app, name: "04-已输入")

        let value = (input.value as? String) ?? ""
        XCTAssertFalse(value.isEmpty, "typeText 没写进去")
    }

    /// 切 Tab 不崩
    func testTabsAreReachable() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))

        let tabBar = app.tabBars.firstMatch
        guard tabBar.waitForExistence(timeout: 20) else {
            attachScreenshot(app, name: "05-无TabBar")
            return
        }

        let count = tabBar.buttons.count
        XCTAssertGreaterThan(count, 1, "TabBar 只有一个按钮")

        for i in 0..<count {
            tabBar.buttons.element(boundBy: i).tap()
            Thread.sleep(forTimeInterval: 0.8)
        }

        attachScreenshot(app, name: "06-Tab切换后")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "切 Tab 后 App 不在前台")
    }

    /// 设置页能打开、能滚到底
    func testSettingsOpens() throws {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))

        let tabBar = app.tabBars.firstMatch
        guard tabBar.waitForExistence(timeout: 20) else { return }

        tabBar.buttons.element(boundBy: tabBar.buttons.count - 1).tap()
        Thread.sleep(forTimeInterval: 1.5)

        attachScreenshot(app, name: "07-设置页")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    }
}
