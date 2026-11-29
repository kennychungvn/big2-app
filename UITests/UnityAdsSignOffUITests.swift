import XCTest

/// 2.1 design sign-off stills with the REAL Unity Ads SDK in test mode (Debug + simulator
/// always initialize with `testMode = true`, so only Unity test creatives can load).
/// Skipped unless the runner has `UNITY_SHOTS=1` (xcodebuild: `TEST_RUNNER_UNITY_SHOTS=1`),
/// so the regular UI-test jobs never depend on Unity's network.
/// Screenshot names match the CI export regex `(HK|TW|DLE)[-A-Za-z0-9]+`.
final class UnityAdsSignOffUITests: XCTestCase {
    private var app: XCUIApplication!

    private var isTaiwan: Bool {
        Bundle(for: UnityAdsSignOffUITests.self).bundleIdentifier?.contains("dalaoer") == true
    }

    private var prefix: String { isTaiwan ? "DLE" : "HK" }

    override func setUpWithError() throws {
        continueAfterFailure = true
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["UNITY_SHOTS"] == "1",
            "Unity test-ad stills run only in the unity-shots workflow (UNITY_SHOTS=1)."
        )
    }

    override func tearDown() {
        if let app, app.state == .runningForeground {
            let probe = app.descendants(matching: .any)["ads.diagnostics"].firstMatch
            if probe.exists {
                let text = probe.label
                print("ADS_DIAGNOSTICS[\(name)]: \(text)")
                let attachment = XCTAttachment(string: text)
                attachment.name = "ads-diagnostics"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        app?.terminate()
        super.tearDown()
    }

    // MARK: - Known names (2.1 fixes: Ledger Done tick #2F5BFF, 52 pt rows)

    func testKnownNamesClassic() { runKnownNames(skin: "classic") }
    func testKnownNamesLedger() { runKnownNames(skin: "ledger") }

    private func runKnownNames(skin: String) {
        launch(skin: skin, liveAds: false, knownNames: "A,B,C,D")
        tap("home.settings")
        element("settings.done")
        reveal("settings.knownNames").tap()
        element("settings.knownName.0")
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        snap("\(prefix)-V21-\(skin)-names-browse")
        tap("settings.knownNames.edit")
        element("settings.knownNames.minus.A")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        snap("\(prefix)-V21-\(skin)-names-edit-done-tick")
        tap("settings.knownNames.minus.B")
        let deleteB = element("settings.knownNames.delete.B")
        waitUntil { deleteB.isHittable }
        snap("\(prefix)-V21-\(skin)-names-edit-delete-open")
    }

    // MARK: - Unity test banner (interstitials removed in 2.1 r3)

    func testUnityTestBanner() {
        launch(skin: "classic", liveAds: true, knownNames: nil)
        let filled = waitForBannerFill("banner.home", timeout: 150)
        snap("\(prefix)-V21-UNITY-home-test-banner")

        tap("home.newSession")
        element("setup.name.0")
        typeNames(isTaiwan ? ["小明", "阿強", "小美", "志明"] : ["小肥", "文仔", "呀權", "呀南"])
        tap("setup.start")
        element("scoreboard.addRound")
        _ = waitForBannerFill("banner.home", timeout: 30)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        snap("\(prefix)-V21-UNITY-scoreboard-empty-test-banner")

        // One round, then the scoring screen with the test banner.
        tap("scoreboard.addRound")
        element("entry.title")
        if isTaiwan {
            tap("pad.win"); tap("pad.10"); tap("pad.13"); tap("pad.5")
            tap("entry.confirm")
        } else {
            tap("pad.win"); tap("pad.5"); tap("pad.9"); tap("pad.13")
        }
        element("result.title")
        tap("result.next")
        element("scoreboard.player.0")
        _ = waitForBannerFill("banner.home", timeout: 30)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        snap("\(prefix)-V21-UNITY-scoreboard-1-round-test-banner")

        // Former finish-interstitial moment: 完場 after 1+ rounds must not show a full-screen ad;
        // the banner stays on the final screen.
        printDiagnostics("before-finish")
        tap("scoreboard.finish")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons[isTaiwan ? "結束" : "完場"].tap()
        XCTAssertFalse(
            app.descendants(matching: .any)["interstitial.close"].waitForExistence(timeout: 2),
            "interstitial must not appear on 完場"
        )
        element("final.title", timeout: 10)
        _ = waitForBannerFill("banner.home", timeout: 30)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        snap("\(prefix)-R3-final-no-interstitial-banner")
        printDiagnostics("after-finish")
        XCTAssertTrue(filled, "Unity test banner never filled on home (see stills)")
    }

    /// After 5 rounds, 入今局 used to show an interstitial. It must open entry instead, banner still on.
    func testR3NoInterstitialAfterFiveRounds() {
        launch(skin: "classic", liveAds: true, knownNames: nil)
        _ = waitForBannerFill("banner.home", timeout: 150)
        tap("home.newSession")
        element("setup.name.0")
        typeNames(isTaiwan ? ["小明", "阿強", "小美", "志明"] : ["小肥", "文仔", "呀權", "呀南"])
        tap("setup.start")
        element("scoreboard.addRound")
        for _ in 0..<5 {
            tap("scoreboard.addRound")
            element("entry.title")
            if isTaiwan {
                tap("pad.win"); tap("pad.10"); tap("pad.13"); tap("pad.5")
                tap("entry.confirm")
            } else {
                tap("pad.win"); tap("pad.5"); tap("pad.9"); tap("pad.13")
            }
            element("result.title")
            tap("result.next")
            element("scoreboard.addRound")
        }
        tap("scoreboard.addRound")
        XCTAssertFalse(
            app.descendants(matching: .any)["interstitial.close"].waitForExistence(timeout: 2),
            "interstitial must not appear after 5 rounds"
        )
        element("entry.title", timeout: 10)
        _ = waitForBannerFill("banner.home", timeout: 15)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        snap("\(prefix)-R3-after-5-rounds-no-interstitial")
        printDiagnostics("after-5-rounds")
    }


    // MARK: - Round 2 stills (designer notes: Ledger banner, 新開一場 keyboard, no-fill)

    func testR2LedgerBanner() {
        launch(skin: "ledger", liveAds: true, knownNames: nil)
        let filled = waitForBannerFill("banner.home", timeout: 150)
        snap("\(prefix)-R2-ledger-home-unity-banner")
        tap("home.newSession")
        element("setup.name.0")
        typeNames(isTaiwan ? ["小明", "阿強", "小美", "志明"] : ["小肥", "文仔", "呀權", "呀南"])
        tap("setup.start")
        element("scoreboard.addRound")
        _ = waitForBannerFill("banner.home", timeout: 30)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        snap("\(prefix)-R2-ledger-scoreboard-unity-banner")
        XCTAssertTrue(filled, "Unity test banner never filled on Ledger home (see stills)")
    }

    func testR2NewSessionSheetKeyboard() {
        launch(skin: "classic", liveAds: true, knownNames: nil)
        let filled = waitForBannerFill("banner.home", timeout: 150)
        tap("home.newSession")
        element("setup.name.0")
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        snap("\(prefix)-R2-sheet-keyboard-down-banner")
        focusNameField(element("setup.name.0"))
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        snap("\(prefix)-R2-sheet-keyboard-up")
        for index in 0..<4 {
            let field = element("setup.name.\(index)")
            if index > 0 { focusNameField(field) }
            field.typeText((isTaiwan ? ["小明", "阿強", "小美", "志明"] : ["小肥", "文仔", "呀權", "呀南"])[index] + "\n")
        }
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        snap("\(prefix)-R2-sheet-keyboard-down-after")
        XCTAssertTrue(filled, "Unity test banner never filled before the sheet (see stills)")
    }

    func testR2NoFillPlaceholder() {
        launch(skin: "classic", liveAds: true, knownNames: nil, extraArgs: ["-uiTestBannerPlacement", "Invalid_Placement_NoFill"])
        // The invalid placement fails fast; give it time, then the suit placeholder must remain.
        RunLoop.current.run(until: Date().addingTimeInterval(20))
        snap("\(prefix)-R2-nofill-home-placeholder")
        let probe = app.descendants(matching: .any)["banner.home"].firstMatch
        XCTAssertTrue(probe.exists)
        XCTAssertEqual(probe.label, "placeholder", "no-fill must keep the placeholder")
        tap("home.newSession")
        element("setup.name.0")
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        snap("\(prefix)-R2-nofill-sheet-placeholder")
        printDiagnostics("nofill")
    }


    // MARK: - Remove Ads (stub store): no banner

    func testRemoveAdsHidesUnityAds() {
        launch(skin: "classic", liveAds: true, knownNames: nil)
        _ = waitForBannerFill("banner.home", timeout: 90)
        snap("\(prefix)-V21-REMOVEADS-before-home")
        tap("home.settings")
        element("settings.done")
        // 關於 / 版本 / privacy sentence (ads still on)
        _ = reveal("settings.privacyPolicy")
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        snap("\(prefix)-R3-settings-about")
        // Back to 購買 so 移除廣告 is tappable (reveal() only swipes up).
        let removeAds = app.descendants(matching: .any)["settings.removeAds"].firstMatch
        let backDeadline = Date().addingTimeInterval(10)
        while !removeAds.isHittable && Date() < backDeadline {
            app.swipeDown()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        tap("settings.removeAds")
        element("settings.adsRemoved")
        _ = reveal("settings.privacyPolicy")
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        snap("\(prefix)-V21-REMOVEADS-settings")
        tap("settings.done")
        element("home.title")
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertFalse(app.descendants(matching: .any)["banner.home"].firstMatch.exists, "banner slot still on home")
        snap("\(prefix)-V21-REMOVEADS-home")

        tap("home.newSession")
        element("setup.name.0")
        typeNames(isTaiwan ? ["小明", "阿強", "小美", "志明"] : ["小肥", "文仔", "呀權", "呀南"])
        tap("setup.start")
        element("scoreboard.addRound")
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        snap("\(prefix)-V21-REMOVEADS-scoreboard")
        tap("scoreboard.finish")
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons[isTaiwan ? "結束" : "完場"].tap()
        element("final.title", timeout: 10)
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        snap("\(prefix)-V21-REMOVEADS-final-no-interstitial")
    }

    // MARK: - Launch / helpers

    private func launch(skin: String, liveAds: Bool, knownNames: String?, extraArgs: [String] = []) {
        app = XCUIApplication()
        var args = [
            "-uiTesting",
            "-AppleLanguages", isTaiwan ? "(zh-Hant-TW)" : "(zh-Hant-HK)",
            "-AppleLocale", isTaiwan ? "zh_TW" : "zh_HK",
            "-skin", skin,
        ]
        args += liveAds ? ["-uiTestLiveBanner"] : ["-uiTestAds"]
        if let knownNames { args += ["-uiTestKnownNames", knownNames] }
        args += extraArgs
        app.launchArguments = args
        app.launch()
        element("home.title", timeout: 30)
        RunLoop.current.run(until: Date().addingTimeInterval(0.9))
    }

    /// Prints the hidden `[Ads]` probe if it is reachable.
    private func printDiagnostics(_ tag: String) {
        let probe = app.descendants(matching: .any)["ads.diagnostics"].firstMatch
        if probe.exists {
            print("ADS_DIAGNOSTICS[\(tag)]: \(probe.label)")
        } else {
            print("ADS_DIAGNOSTICS[\(tag)]: probe not reachable (full-screen ad on top)")
        }
    }

    /// `banner.home` / `banner.sheet` report "filled" once Unity returned a banner.
    private func waitForBannerFill(_ id: String, timeout: TimeInterval) -> Bool {
        let probe = app.descendants(matching: .any)[id].firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if probe.exists, (probe.value as? String) == "filled" || probe.label == "filled" {
                RunLoop.current.run(until: Date().addingTimeInterval(1.5))
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return false
    }

    private func typeNames(_ names: [String]) {
        for (index, name) in names.enumerated() {
            let field = element("setup.name.\(index)")
            focusNameField(field)
            let clear = app.descendants(matching: .any)["setup.name.clear.\(index)"].firstMatch
            if clear.exists, clear.isHittable {
                clear.tap()
                focusNameField(field)
            }
            field.typeText(name + "\n")
        }
    }

    private func focusNameField(_ field: XCUIElement) {
        for _ in 1...3 {
            field.tap()
            let deadline = Date().addingTimeInterval(20)
            while Date() < deadline {
                if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
        }
    }

    private func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @discardableResult
    private func element(_ id: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "missing \(id)", file: file, line: line)
        return element
    }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(id, file: file, line: line)
        waitUntil(file: file, line: line) { target.isHittable }
        target.tap()
    }

    private func waitUntil(timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTFail("condition not met in \(timeout)s", file: file, line: line)
    }

    private func reveal(_ id: String, timeout: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = app.descendants(matching: .any)[id].firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while !target.exists && Date() < deadline {
            app.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(target.waitForExistence(timeout: 2), "missing \(id)", file: file, line: line)
        while !target.isHittable && Date() < deadline {
            app.swipeUp()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return target
    }
}
