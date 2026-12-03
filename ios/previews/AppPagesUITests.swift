import XCTest

/// These exercise actual production SwiftUI buttons with disposable service
/// adapters. Persistence/navigation correctness has separate production tests.
final class AppPagesUITests: XCTestCase {
    func testCoastAndGTA6StyleSelectionUsesRealSettingsCommands() {
        let app = launch("page-style-coast")
        let preview = app.buttons["display.style.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.label, "海岸导航 白天预览")
        XCTAssertEqual(app.staticTexts["style.preview.command"].label, "主题指令：#t,13,1")
        app.buttons["display.style"].tap()
        app.buttons["GTA6"].tap()
        XCTAssertEqual(preview.label, "GTA6 白天预览")
        XCTAssertEqual(app.staticTexts["style.preview.command"].label, "主题指令：#t,14,1")
        app.segmentedControls["style.preview.palette"].buttons["夜间"].tap()
        XCTAssertEqual(preview.label, "GTA6 夜间预览")
        XCTAssertEqual(app.staticTexts["style.preview.command"].label, "主题指令：#t,14,1")
        app.buttons["display.style"].tap()
        app.buttons["GTA5"].tap()
        XCTAssertTrue(preview.exists)
        XCTAssertEqual(preview.label, "GTA5 夜间预览")
        XCTAssertEqual(app.staticTexts["style.preview.command"].label, "主题指令：#t,2,1")
    }

    func testFloatingStylePreviewRemainsVisibleAndOpensWithoutChangingTheme() {
        let app = launch("page-style-floating")
        let preview = app.buttons["display.style.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.label, "悬浮导航 白天预览")
        let command = app.staticTexts["style.preview.command"].label
        let navigation = app.staticTexts["style.preview.navigation"]
        XCTAssertEqual(navigation.label, "测试导航：正在导航 · 开始 0 · 停止 0")
        preview.tap()
        let expanded = app.descendants(matching: .any)
            .matching(identifier: "display.style.preview.large").firstMatch
        XCTAssertTrue(expanded.waitForExistence(timeout: 3))
        XCTAssertEqual(navigation.label, "测试导航：正在导航 · 开始 0 · 停止 0")
        app.buttons["display.style.preview.close"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["style.preview.command"].label, command)
        preview.tap()
        app.segmentedControls["display.style.preview.palette"].buttons["夜间"].tap()
        XCTAssertEqual(expanded.label, "悬浮导航 夜间预览")
        XCTAssertEqual(navigation.label, "测试导航：正在导航 · 开始 0 · 停止 0")
        app.buttons["display.style.preview.selection"].tap()
        app.buttons["海岸导航"].tap()
        XCTAssertEqual(expanded.label, "海岸导航 夜间预览")
        XCTAssertEqual(navigation.label, "测试导航：正在导航 · 开始 0 · 停止 0")
        app.buttons["display.style.preview.close"].tap()
        XCTAssertEqual(preview.label, "海岸导航 夜间预览")
        XCTAssertEqual(app.staticTexts["style.preview.command"].label, "主题指令：#t,13,1")
    }

    func testAudioVolumeAndPhysicalButtonSettings() {
        var app = launch("page-device-connected")
        selectTab("设置", app: app)
        app.buttons["settings.voice"].tap()
        let volume = app.sliders["audio.navigation.volume"]
        reveal(volume, app: app)
        XCTAssertEqual(app.staticTexts["audio.navigation.volume.value"].label, "100%")
        volume.adjust(toNormalizedSliderPosition: 0.25)
        XCTAssertEqual(app.staticTexts["audio.navigation.volume.value"].label, "25%")
        selectTab("圆屏", app: app)
        reveal(app.buttons["device.music.open"], app: app)
        app.buttons["device.music.open"].tap()
        let swap = app.switches["media.buttons.swap"]
        for _ in 0..<8 {
            if swap.exists && swap.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(swap.isEnabled && swap.isHittable)
        swap.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        assertValue("1", for: swap)
        XCTAssertTrue(app.staticTexts["按键已同步"].waitForExistence(timeout: 3))
        swap.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        assertValue("0", for: swap)
        goBack(app)
        selectTab("设置", app: app)
        XCTAssertEqual(app.staticTexts["audio.navigation.volume.value"].label, "25%")
        app = launch("page-voice-call")
        let callStatus = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "正在通话")
        ).firstMatch
        XCTAssertTrue(callStatus.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["导航播报已暂停"].exists)
    }
    func testDayNightSwitchPreservesActiveNavigation() {
        let app = launch("page-home-active-muted")
        selectTab("圆屏", app: app)
        selectPicker("palette.mode", option: "夜间", app: app)
        XCTAssertEqual(app.staticTexts["preview-theme"].label, "夜间")
        selectPicker("palette.mode", option: "白天", app: app)
        XCTAssertEqual(app.staticTexts["preview-theme"].label, "白天")
        XCTAssertEqual(app.staticTexts["preview-navigation-counts"].label, "测试导航调用：开始 0 · 停止 0")
        selectTab("导航", app: app)
        XCTAssertTrue(app.buttons["回到导航"].isHittable)
        XCTAssertTrue(app.buttons["navigation.resumeVoice"].exists)
    }
    private func launch(_ scene: String, extraArguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [scene] + extraArguments
        app.launch()
        if scene.hasPrefix("page-vias-editor") {
            XCTAssertTrue(app.buttons["vias.apply"].waitForExistence(timeout: 10))
        } else {
            XCTAssertTrue(app.staticTexts["界面自测 · 合成输入 · 未接真机"].waitForExistence(timeout: 10))
        }
        return app
    }

    private func selectTab(_ title: String, app: XCUIApplication) {
        let tab = app.tabBars.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "Missing native tab: \(title)")
        XCTAssertTrue(tab.isHittable)
        tab.tap()
    }

    private func reveal(_ element: XCUIElement, app: XCUIApplication,
                        file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<8 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.exists && element.isHittable,
                      "Control is not reachable: \(element)\n\(app.debugDescription)",
                      file: file, line: line)
    }

    private func goBack(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
    }

    private func assertValue(_ expected: String, for element: XCUIElement,
                             timeout: TimeInterval = 3,
                             file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "value == %@", expected)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed,
                       "Expected control value \(expected), got \(element.value ?? "nil")",
                       file: file, line: line)
    }

    private func recordScreen(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func selectPicker(_ identifier: String, option: String, app: XCUIApplication) {
        let picker = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        reveal(picker, app: app)
        picker.tap()
        let button = app.buttons[option]
        if button.waitForExistence(timeout: 2) { button.tap() }
        else {
            let label = app.staticTexts[option]
            XCTAssertTrue(label.waitForExistence(timeout: 5))
            label.tap()
        }
    }
    func testMainTabsRemainReachable() {
        var app = launch("page-home-top")
        for title in ["圆屏", "设置", "导航"] {
            selectTab(title, app: app)
        }
        app = launch("page-home-cruising")
        var refreshes = 0
        for title in ["导航", "圆屏", "设置", "导航"] {
            selectTab(title, app: app)
            let refresh = app.buttons["cruise.map.refresh"]
            XCTAssertTrue(refresh.isHittable, "Cruise refresh remains reachable: \(title)")
            XCTAssertTrue(refresh.isEnabled, "Active map transfer must remain recoverable")
            XCTAssertEqual(app.staticTexts["cruise.map.refresh.title"].label, "巡航中 · 48 km/h")
            XCTAssertEqual(app.staticTexts["cruise.map.refresh.status"].label, "正在更新圆屏地图")
            refresh.tap(); refreshes += 1
            XCTAssertEqual(app.staticTexts["cruise.map.refresh.message"].label, "测试路网刷新请求：\(refreshes)")
            if title == "圆屏" {
                let currentMapRefresh = app.buttons["map.current.refresh"]
                for _ in 0..<6 {
                    if currentMapRefresh.exists && currentMapRefresh.isHittable { break }
                    app.swipeUp()
                }
                XCTAssertTrue(currentMapRefresh.isHittable)
                currentMapRefresh.tap(); refreshes += 1
                XCTAssertEqual(app.staticTexts["cruise.map.refresh.message"].label, "测试路网刷新请求：\(refreshes)")
                app.swipeDown()
                app.buttons["device.connection.open"].tap()
                XCTAssertTrue(app.buttons["device.sheet.search"].label.contains("断开"),
                    "Refreshing must preserve the display connection")
                goBack(app)
            }
        }
        app.buttons["home.panel.toggle"].tap()
        XCTAssertTrue(app.buttons["cruise.map.refresh"].isHittable)
        app.buttons["home.panel.toggle"].tap()
        XCTAssertTrue(app.buttons["cruise.map.refresh"].isHittable)
        app = launch("page-home-cruising-disconnected")
        XCTAssertTrue(app.buttons["cruise.map.refresh"].isEnabled, "A disconnected display must not block refresh")
        app.buttons["cruise.map.refresh"].tap()
        XCTAssertEqual(app.staticTexts["cruise.map.refresh.message"].label, "测试路网刷新请求：1")
        for scene in ["page-home-cruising-map-off", "page-home-cruising-radar"] {
            app = launch(scene)
            XCTAssertFalse(app.buttons["cruise.map.refresh"].isEnabled)
        }
    }
    func testContinueSavedPreparationCallsControlOnce() {
        let app = launch("page-maintenance-saved")
        let button = app.buttons["preparation-continue"]
        XCTAssertTrue(button.waitForExistence(timeout: 10)); button.tap()
        XCTAssertFalse(button.exists)
        XCTAssertTrue(app.staticTexts["preview-action-counts"].label.contains("继续 1"))
        XCTAssertFalse(app.buttons["结束导航"].exists)
    }
    func testDiscardSavedPreparation() {
        let app = launch("page-maintenance-saved")
        app.buttons["preparation-discard"].tap()
        XCTAssertFalse(app.buttons["preparation-continue"].exists)
        XCTAssertTrue(app.staticTexts["preview-action-counts"].label.contains("放弃 1"))
    }
    func testMismatchedStyleRemainsRecoverable() {
        let app = launch("page-maintenance-mismatch")
        app.buttons["preparation-continue"].tap()
        XCTAssertTrue(app.buttons["preparation-continue"].exists)
        XCTAssertTrue(app.staticTexts["preview-action-counts"].label.contains("继续 1"))
        XCTAssertFalse(app.buttons["结束导航"].exists)
    }
    func testSavingAndFailureDoNotDisableMaintenance() {
        for scene in ["page-maintenance-saving", "page-maintenance-failed", "page-maintenance-too-large"] {
            let app = launch(scene)
            XCTAssertTrue(app.buttons["preparation-continue"].isEnabled)
            XCTAssertTrue(app.buttons["preparation-discard"].isEnabled)
        }
    }
    func testLargeFontBottomTabsRemainReachable() {
        for scene in ["page-home-large-font", "page-home-cruising-large-font"] {
            let app = launch(scene)
            for title in ["导航", "圆屏", "设置"] {
                let tab = app.tabBars.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
                XCTAssertTrue(tab.isHittable)
            }
            if scene.contains("cruising") {
                XCTAssertTrue(app.buttons["cruise.map.refresh"].isHittable)
                XCTAssertTrue(app.buttons["home.panel.toggle"].isHittable)
            }
        }
    }
    func testLargeFontSimulationControlsRemainReachable() {
        let app = launch("page-navigation-drive-muted-large-font")
        let home = app.buttons["navigation.home"]
        let voice = app.buttons["navigation.resumeVoice"]
        let speed = app.buttons["navigation.simulate.speed"]
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        XCTAssertTrue(home.isHittable)
        XCTAssertTrue(voice.isHittable)
        XCTAssertTrue(speed.waitForExistence(timeout: 5))
        XCTAssertTrue(speed.isHittable)
        let lanes = app.images["navigation.sdk.lanes"]
        XCTAssertTrue(lanes.exists)
        XCTAssertTrue(lanes.label.contains("4 条车道"))
    }

    func testJourneyLibraryEmptyRenameAndDelete() {
        var app = launch("page-journeys-empty")
        XCTAssertTrue(app.staticTexts["在路线方案下收藏整条行程，即可在这里使用。"].exists)
        app = launch("page-journeys-populated")
        XCTAssertTrue(app.staticTexts["测试周末三站行程"].exists)
        app.buttons.matching(NSPredicate(format: "label == %@", "改名")).firstMatch.tap()
        let field = app.textFields["行程名称（最多80字）"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "测试周末三站行程".count) + "Renamed preview trip")
        app.buttons["保存"].tap()
        XCTAssertTrue(app.staticTexts["Renamed preview trip"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["测试周末三站行程"].exists)
        app.buttons.matching(NSPredicate(format: "label == %@", "删除")).firstMatch.tap()
        XCTAssertFalse(app.staticTexts["Renamed preview trip"].exists)
        XCTAssertTrue(app.staticTexts["测试摩托车三站行程"].exists)
    }

    func testSavedJourneyRequiresFreshPhoneLocation() {
        let app = launch("page-journeys-populated")
        app.buttons.matching(NSPredicate(format: "label == %@", "从当前位置规划")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["请等待新的手机定位，再使用常用行程"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["测试周末三站行程"].exists)
        XCTAssertFalse(app.buttons["结束导航"].exists)
    }

    func testViaDraftCancelPreservesOriginalOrder() {
        let app = launch("page-vias-editor")
        app.buttons["vias.down.0"].tap()
        app.buttons["vias.delete.2"].tap()
        app.buttons["vias.cancel"].tap()
        let committed = app.staticTexts["preview-vias-committed"]
        XCTAssertTrue(committed.waitForExistence(timeout: 5))
        XCTAssertEqual(committed.label, "测试补给站 → 测试观景台 → 测试午餐点")
        XCTAssertEqual(app.staticTexts["preview-vias-callbacks"].label, "应用 0 · 取消 1")
        app.buttons["preview-vias-open"].tap()
        XCTAssertTrue(app.staticTexts["1. 测试补给站"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["3. 测试午餐点"].exists)
    }

    func testViaDraftAppliesReorderAndDeletionOnce() {
        let app = launch("page-vias-editor")
        app.buttons["vias.down.0"].tap()
        app.buttons["vias.delete.2"].tap()
        app.buttons["vias.apply"].tap()
        let committed = app.staticTexts["preview-vias-committed"]
        XCTAssertTrue(committed.waitForExistence(timeout: 5))
        XCTAssertEqual(committed.label, "测试观景台 → 测试补给站")
        XCTAssertEqual(app.staticTexts["preview-vias-callbacks"].label, "应用 1 · 取消 0")
    }

    func testMutedHomeRestoresVoiceInPlace() {
        let app = launch("page-home-active-muted")
        XCTAssertTrue(app.buttons["navigation.resumeVoice"].exists)
        app.buttons["navigation.resumeVoice"].tap()
        XCTAssertFalse(app.buttons["navigation.resumeVoice"].exists)
        XCTAssertTrue(app.buttons["回到导航"].exists)
        XCTAssertEqual(app.staticTexts["preview-navigation-counts"].label, "测试导航调用：开始 0 · 停止 0")
    }

    func testReturnToDriveNavigationDoesNotStartOrStopTrip() {
        var app = launch("page-home-active-muted")
        for _ in 0..<2 {
            app.buttons["回到导航"].tap()
            if app.buttons["navigation.more"].exists { app.buttons["navigation.more"].tap() }
            let home = app.buttons["navigation.home"]
            XCTAssertTrue(home.waitForExistence(timeout: 5))
            let surface = app.descendants(matching: .any)
                .matching(identifier: "preview-sdk-drive-surface").firstMatch
            XCTAssertTrue(surface.waitForExistence(timeout: 5))
            XCTAssertEqual(surface.value as? String, "实例 1 · 注册 1 · 移除 0",
                           "Returning to the same trip reuses its registered SDK view")
            XCTAssertGreaterThan(surface.frame.width, app.frame.width * 0.8)
            XCTAssertGreaterThan(surface.frame.height, app.frame.height * 0.6,
                                 "The retained UIKit view must be mounted and fill its new container")
            home.tap()
            XCTAssertTrue(app.staticTexts["导航中"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["navigation.resumeVoice"].exists)
        }
        selectTab("圆屏", app: app)
        let refresh = app.buttons["map.current.refresh"]
        for _ in 0..<6 {
            if refresh.exists && refresh.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(refresh.isHittable)
        refresh.tap()
        XCTAssertEqual(app.staticTexts["map.current.refresh.message"].label, "测试路网刷新请求：1")
        XCTAssertTrue(app.staticTexts["导航中"].exists)
        XCTAssertEqual(app.staticTexts["preview-navigation-counts"].label, "测试导航调用：开始 0 · 停止 0")

        app = launch("page-planner-drive-top", extraArguments: ["start-failure-retry"])
        let start = app.buttons["navigation.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 5) && start.isEnabled)
        XCTAssertTrue(app.buttons["home.route.1"].exists)
        start.tap()
        let failure = app.descendants(matching: .any)
            .matching(identifier: "navigation.start.failure").firstMatch
        XCTAssertTrue(failure.waitForExistence(timeout: 3))
        let failureMessage = app.staticTexts["定位尚未更新：请等待新的手机定位，再重新规划"]
        XCTAssertTrue(failureMessage.waitForExistence(timeout: 3),
                      "The rejected-start reason must be visible:\n\(app.debugDescription)")
        XCTAssertFalse(start.isEnabled)
        XCTAssertFalse(app.buttons["home.route.1"].exists,
                       "Retained route cards cannot obscure the rejected start")
        let retry = app.buttons["home.plan"]
        XCTAssertTrue(retry.isHittable)
        recordScreen("navigation-start-rejected-retry-visible", app: app)
        retry.tap()
        XCTAssertTrue(start.isEnabled)
        XCTAssertFalse(failure.exists)
        start.tap()
        let home = app.buttons["navigation.home"]
        XCTAssertTrue(home.waitForExistence(timeout: 5))
        home.tap()
        XCTAssertTrue(app.buttons["回到导航"].waitForExistence(timeout: 5))
        XCTAssertFalse(start.isEnabled, "An active trip cannot be started a second time")
    }

    func testIndependentNavigationRestoresVoiceWithoutStopping() {
        let app = launch("page-navigation-independent-muted")
        app.buttons["navigation.more"].tap()
        XCTAssertTrue(app.staticTexts["导航语音已静音"].exists)
        app.buttons["navigation.resumeVoice"].tap()
        XCTAssertTrue(app.staticTexts["导航语音播报已开启"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["返回首页"].exists)
        XCTAssertTrue(app.staticTexts["沿测试道路直行"].exists)
    }
    func testMapHomeSearchKeepsMotorcyclePlanningExplicit() {
        var app = launch("page-home-search-flow")
        XCTAssertTrue(app.buttons["home.search.open"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["home.locate"].isHittable)
        app.buttons["home.search.open"].tap()
        let field = app.textFields["home.search"]
        XCTAssertTrue(field.waitForExistence(timeout: 5),
                      "Search input is unavailable:\n\(app.debugDescription)")
        field.tap(); field.typeText("test")
        XCTAssertEqual(field.value as? String, "test", "Typing stays in the independent search field")
        app.buttons["home.search.submit"].tap()
        let result = app.buttons.containing(.staticText, identifier: "测试目的地").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5)); result.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "home.place.details").firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["preview-home-plan-count"].label, "测试路线调用：规划 0 · 开始 0")
        XCTAssertFalse(app.buttons["navigation.start"].exists, "Inspecting a result must not plan or start navigation")
        recordScreen("home-selected-place-before-planning", app: app)
        app.buttons["home.map.confirm"].tap()
        XCTAssertEqual(app.staticTexts["preview-home-plan-count"].label, "测试路线调用：规划 1 · 开始 0")
        let picker = app.segmentedControls["home.travelMode"]
        XCTAssertTrue(picker.buttons.matching(NSPredicate(format: "label == %@", "摩托车")).firstMatch.exists)
        XCTAssertTrue(picker.buttons.matching(NSPredicate(format: "label == %@", "汽车")).firstMatch.exists)
        let destination = app.buttons["home.route.destination"]
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        XCTAssertTrue(destination.label.contains("测试目的地"),
                      "The selected destination remains visible in the route endpoint control")
        let preference = app.descendants(matching: .any).matching(identifier: "home.route.preferences").firstMatch
        reveal(preference, app: app)
        preference.tap()
        reveal(app.textFields["sdk.motorcycle.plate"], app: app)
        XCTAssertEqual(app.webViews.count, 0, "SDK planning never opens the old web route flow")
        XCTAssertFalse(app.buttons["navigation.end"].exists)
        app = launch("page-home-map-point-test")
        app.buttons["home.perspective"].tap()
        XCTAssertEqual(app.buttons["home.perspective"].value as? String, "三维")
        app.buttons["preview.map.pick"].tap()
        XCTAssertTrue(app.buttons["home.map.confirm"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["navigation.start"].exists, "A map tap must not start or plan a trip")
        app.buttons["home.map.cancel"].tap()
        XCTAssertFalse(app.buttons["home.map.confirm"].exists)
        app.buttons["preview.map.pick"].tap()
        app.buttons["home.map.confirm"].tap()
        XCTAssertEqual(app.staticTexts["preview-home-plan-count"].label, "测试路线调用：规划 1 · 开始 0")
        let launchNavigation = app.buttons["navigation.start"]
        XCTAssertTrue(launchNavigation.waitForExistence(timeout: 5))
        XCTAssertFalse(launchNavigation.isEnabled, "Planning is not complete in this disposable adapter")
        XCTAssertFalse(app.buttons["回到导航"].exists)

        app = launch("page-home-search-flow")
        app.buttons["home.search.open"].tap()
        app.buttons["home.search.category.fuel"].tap()
        let categoryResult = app.buttons.containing(.staticText, identifier: "测试目的地").firstMatch
        XCTAssertTrue(categoryResult.waitForExistence(timeout: 5))
        app.buttons["home.search.shortcut.home"].tap()
        categoryResult.tap()
        XCTAssertTrue(app.staticTexts["home.search.savedHint"].waitForExistence(timeout: 5))
        app.buttons["home.search.shortcut.home"].tap()
        XCTAssertTrue(app.buttons["home.map.confirm"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["preview-home-plan-count"].label, "测试路线调用：规划 0 · 开始 0",
            "Setting and opening Home never starts a trip")
    }

    func testIndependentCompactControlsExpandWithoutEndingTrip() {
        let app = launch("page-navigation-independent")
        XCTAssertTrue(app.buttons["navigation.overview"].isHittable)
        XCTAssertTrue(app.buttons["navigation.resumeVoice"].isHittable)
        XCTAssertFalse(app.buttons["navigation.end"].exists)
        app.buttons["navigation.more"].tap()
        XCTAssertTrue(app.buttons["navigation.home"].waitForExistence(timeout: 5))
        app.swipeUp()
        XCTAssertTrue(app.buttons["navigation.end"].exists)
        app.buttons["navigation.more"].tap()
        XCTAssertTrue(app.buttons["navigation.overview"].exists)
    }

    func testRoundDeviceConnectionSearchAndStopUseLiveState() {
        let app = launch("page-device-connected")
        XCTAssertEqual(app.staticTexts["device.name"].label, "MotoNav-测试圆屏")
        let power = app.descendants(matching: .any).matching(identifier: "device.battery").firstMatch
        XCTAssertEqual(power.value as? String, "83%")
        app.buttons["device.connection.open"].tap()
        let status = app.descendants(matching: .any).matching(identifier: "device.sheet.connection").firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("已连接"))
        app.buttons["device.sheet.search"].tap()
        XCTAssertTrue(status.label.contains("未连接"))
        app.buttons["device.sheet.search"].tap()
        XCTAssertTrue(status.label.contains("正在寻找圆屏"))
        XCTAssertEqual(app.buttons["device.sheet.search"].label, "停止搜索")
        app.buttons["device.sheet.search"].tap()
        XCTAssertTrue(status.label.contains("未连接"))
        goBack(app)
        XCTAssertTrue(app.tabBars.buttons.matching(NSPredicate(format: "label == %@", "导航")).firstMatch.isHittable)
        XCTAssertNotEqual(app.descendants(matching: .any).matching(identifier: "device.battery").firstMatch.value as? String, "83%")
    }

    func testDeviceSettingsAndNotificationsRemainReachable() {
        let app = launch("page-device-connected")
        reveal(app.buttons["device.notifications.open"], app: app)
        app.buttons["device.notifications.open"].tap()
        XCTAssertTrue(app.buttons["notifications.preview.test"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["notifications.preview.test"].isEnabled)
        goBack(app)
        selectTab("设置", app: app)
        app.buttons["settings.maps"].tap()
        XCTAssertTrue(app.navigationBars["地图与天气"].waitForExistence(timeout: 5))
    }

    func testInitialMapHasExactlyThreePrimaryDestinations() {
        let app = launch("page-home-top")
        XCTAssertTrue(app.buttons["home.search.open"].isHittable)
        XCTAssertEqual(app.tabBars.buttons.count, 3)
        for title in ["导航", "圆屏", "设置"] {
            let tab = app.tabBars.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
            XCTAssertTrue(tab.isHittable)
        }
        for staleTitle in ["圆屏显示", "导航语音", "地图 Key"] {
            XCTAssertFalse(app.tabBars.buttons.matching(
                NSPredicate(format: "label == %@", staleTitle)).firstMatch.exists)
        }
        recordScreen("three-tabs-map-home", app: app)
    }

    func testUnifiedDeviceControlsAndReturnNavigation() {
        let app = launch("page-device-connected")
        XCTAssertEqual(app.staticTexts.matching(identifier: "device.name").count, 1)
        XCTAssertFalse(app.buttons["device.display.open"].exists)
        XCTAssertFalse(app.buttons["device.settings.open"].exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "display.style").firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "palette.mode").firstMatch.exists)
        recordScreen("round-screen-unified-workspace", app: app)
        app.buttons["device.adjustments.open"].tap()
        reveal(app.switches["display.brightness.auto"], app: app)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "display.rotation").firstMatch.exists)
        recordScreen("round-screen-direction-brightness", app: app)
        goBack(app)
        app.buttons["device.elements.open"].tap()
        XCTAssertTrue(app.switches["路程进度环"].waitForExistence(timeout: 5))
        reveal(app.switches["显示地图"], app: app)
        recordScreen("round-screen-navigation-elements", app: app)
        goBack(app)
        reveal(app.buttons["device.music.open"], app: app)
        app.buttons["device.music.open"].tap()
        let mediaRefresh = app.buttons["media.metadata.refresh"]
        reveal(mediaRefresh, app: app)
        XCTAssertTrue(mediaRefresh.isEnabled)
        mediaRefresh.tap()
        XCTAssertTrue(app.staticTexts["测试歌曲信息恢复请求：1"].waitForExistence(timeout: 5))
        recordScreen("round-screen-music-buttons", app: app)
        reveal(app.switches["media.buttons.swap"], app: app)
        reveal(app.switches["逐句歌词"], app: app)
        goBack(app)
        reveal(app.buttons["device.refresh.open"], app: app)
        app.buttons["device.refresh.open"].tap()
        XCTAssertTrue(app.switches["快速刷屏"].waitForExistence(timeout: 5))
        recordScreen("round-screen-refresh", app: app)
        goBack(app)
        XCTAssertTrue(app.navigationBars["圆屏"].exists)
        XCTAssertEqual(app.tabBars.buttons.count, 3)
    }

    func testGeneralSettingsHierarchyReturnsWithoutDuplicateAccessoryControls() {
        let app = launch("page-settings-top")
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        for identifier in ["settings.voice", "settings.offline", "settings.maps", "settings.appearance", "settings.diagnostics"] {
            reveal(app.buttons[identifier], app: app)
        }
        XCTAssertFalse(app.buttons["device.elements.open"].exists)
        recordScreen("general-settings-root", app: app)
        app.buttons["settings.appearance"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "device.appearance").firstMatch.waitForExistence(timeout: 5))
        recordScreen("general-settings-appearance", app: app)
        goBack(app)
        app.swipeDown()
        reveal(app.buttons["settings.voice"], app: app)
        app.buttons["settings.voice"].tap()
        reveal(app.sliders["audio.navigation.volume"], app: app)
        recordScreen("general-settings-voice", app: app)
        goBack(app)
        app.buttons["settings.offline"].tap()
        XCTAssertTrue(app.navigationBars["离线地图"].waitForExistence(timeout: 5))
        recordScreen("general-settings-offline-maps", app: app)
        goBack(app)
        app.buttons["settings.maps"].tap()
        XCTAssertTrue(app.navigationBars["地图与天气"].waitForExistence(timeout: 5))
        recordScreen("general-settings-map-weather", app: app)
        goBack(app)
        XCTAssertTrue(app.navigationBars["设置"].exists)
        selectTab("圆屏", app: app)
        XCTAssertTrue(app.buttons["device.adjustments.open"].waitForExistence(timeout: 5))
    }
}
