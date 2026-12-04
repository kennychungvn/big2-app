import XCTest

/// Build 77/79 「入名 / 入分 / 切換外觀 freeze 幾秒然後閃退」: plays several rounds and switches
/// skins back and forth, timing every step. A main-thread hang shows up as a step that takes
/// far longer than usual (XCUITest waits for the app to go idle after each tap).
/// Runs in HK (`Big2UITests`) and TW (`DaLaoErUITests`). With `HANG_TEST_SDK_ADS=1` the real
/// Unity Ads SDK starts under `-uiTesting`, which skips the ATT prompt and keeps the
/// static ad-band placeholder (no live banner web view), so the 8 s budget
/// measures the app going idle rather than a demo creative. `testLiveBannerMainThreadDuringNameEntry`
/// remounts the live demo banner and judges lag from an in-app main-thread watchdog,
/// not from XCUITest wait-for-idle.
final class HangUITests: XCTestCase {
    private var app: XCUIApplication!
    private var timings: [String] = []

    private var isTaiwan: Bool {
        Bundle(for: HangUITests.self).bundleIdentifier?.contains("dalaoer") == true
    }

    private var realAds: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["HANG_TEST_SDK_ADS"] == "1" || env["HANG_TEST_REAL_ADS"] == "1"
    }

    /// Set by the hang-demo-ads CI job (`TEST_RUNNER_HANG_CI_RECORD_ONLY`).
    /// Soft 2 s limit stays the local/device fail line. On CI we only record
    /// stalls under 20 s, so the known Intel-simulator keyboard hitch (~5 s
    /// after warm-up, run 47282911128) does not fail the job. A stall ≥ 20 s
    /// is still a failure: that is a real hang, not CI noise.
    private var ciRecordOnly: Bool {
        ProcessInfo.processInfo.environment["HANG_CI_RECORD_ONLY"] == "1"
    }

    /// Generous for slow Intel CI simulators; a real hang is many seconds.
    private let maxStep: TimeInterval = 8

    override func setUp() {
        continueAfterFailure = true
    }

    override func tearDown() {
        let attachment = XCTAttachment(string: timings.joined(separator: "\n"))
        attachment.name = "timings"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("TIMINGS\n" + timings.joined(separator: "\n"))
    }

    func testRoundsAndSkinSwitchClassic() { run(skin: "classic") }
    func testRoundsAndSkinSwitchLedger() { run(skin: "ledger") }

    /// Filled live demo banner + in-app main-thread stall detector. XCUITest step
    /// times may still be long (wait-for-idle on the WKWebView); the verdict is
    /// whether the main thread itself paused ≥ 250 ms while a name field was focused.
    func testLiveBannerMainThreadDuringNameEntry() throws {
        try XCTSkipUnless(realAds, "live banner probe runs only in the SDK demo-ad hang job")
        app = XCUIApplication()
        app.launchArguments = [
            "-uiTesting", "-uiTestRealIcon",
            "-uiTestLiveBanner", "-uiTestHangDetector",
            "-AppleLanguages", isTaiwan ? "(zh-Hant-TW)" : "(zh-Hant-HK)",
            "-AppleLocale", isTaiwan ? "zh_TW" : "zh_HK",
            "-skin", "classic",
        ]
        app.launch()
        dismissSystemAlerts(wait: 1)
        settle(8)
        // The banner must fill on the home screen before 新開一場 opens, so the
        // first load is not still in flight when the sheet and keyboard appear.
        let homeBanner = element("banner.home", timeout: 20)
        let homeFillDeadline = Date().addingTimeInterval(20)
        while Date() < homeFillDeadline {
            let value = (homeBanner.value as? String) ?? homeBanner.label
            if value.contains("filled") { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let homeState = (homeBanner.value as? String) ?? homeBanner.label
        print("HOME_BANNER_STATE \(homeState)")
        // XCUITest can miss the first CTA tap once the live banner has filled
        // (57c5eaa recording: empty home still on screen). The CTA itself does
        // not move, and the overlay is only the bottom 60 pt slot.
        openNameEntryFromHome(budget: nil)
        // Keyboard warm-up. The first keyboard presentation in a fresh simulator loads the
        // keyboard / text-input stack and stalls the main thread for seconds on CI VMs with
        // or without a live banner (HK control run 47276305975: stub ads and placeholder-only
        // runs stalled 6.6 s / 9.4 s on the first focus). That is simulator cost, not the app,
        // so bring the keyboard up once, dismiss it, and measure only the stalls after it.
        let warmField = element("setup.name.0", timeout: 30)
        timed("warm-up focus", budget: nil) { warmField.tap() }
        // Never typeText unless the field has focus: run 47288414865 failed
        // warm-up dismiss with "Neither element nor any descendant has keyboard focus".
        timed("warm-up dismiss", budget: nil) { dismissKeyboardWarmUp(from: warmField) }
        settle(3)
        let warmReportEl = element("hangDetector.report", timeout: 30)
        let warmReport = (warmReportEl.value as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? warmReportEl.label
        let warmEventCount = Self.events(in: warmReport).count
        print("HANG_DETECTOR_WARMUP \(warmReport)")
        let names = ["小明", "阿強", "小美", "志明"]
        for (index, name) in names.enumerated() {
            let field = element("setup.name.\(index)", timeout: 30)
            timed("focus name \(index)", budget: nil) { field.tap() }
            timed("type name \(index)", budget: nil) { field.typeText(name + "\n") }
        }
        settle(1)
        let sheetBanner = element("banner.sheet", timeout: 20)
        let fillDeadline = Date().addingTimeInterval(25)
        while Date() < fillDeadline {
            let value = (sheetBanner.value as? String) ?? sheetBanner.label
            if value.contains("filled") { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let bannerState = (sheetBanner.value as? String) ?? sheetBanner.label
        print("SHEET_BANNER_STATE \(bannerState)")
        let stateAttachment = XCTAttachment(string: bannerState)
        stateAttachment.name = "sheet-banner-state"
        stateAttachment.lifetime = .keepAlways
        add(stateAttachment)
        snap("sheet-live-banner")
        XCTAssertTrue(bannerState.contains("filled"), "sheet banner did not fill (demo ad): \(bannerState)")
        let reportEl = element("hangDetector.report", timeout: 30)
        let report = (reportEl.value as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? reportEl.label
        print("HANG_DETECTOR_REPORT \(report)")
        let attachment = XCTAttachment(string: report)
        attachment.name = "hang-detector"
        attachment.lifetime = .keepAlways
        add(attachment)
        // Stalls recorded during the warm-up (first keyboard load) are reported but not judged.
        let measured = Self.events(in: report).dropFirst(warmEventCount).filter(\.editing)
        let editingMax = measured.map(\.ms).max() ?? 0
        print("HANG_DETECTOR_MEASURED warmupEvents=\(warmEventCount) measuredEditingMax=\(editingMax) full=\(report)")
        // Keyboard presentation can hitch a few hundred ms; a user-visible freeze is seconds.
        // Locally the fail line is 2000 ms. On CI (`HANG_CI_RECORD_ONLY=1`) we log that
        // soft limit but only fail at 20000 ms.
        let failLimit = ciRecordOnly ? 20000 : 2000
        if ciRecordOnly {
            print("HANG_DETECTOR_CI_RECORD_ONLY failLimit=\(failLimit) softLimit=2000 measuredEditingMax=\(editingMax)")
        }
        XCTAssertLessThan(editingMax, failLimit, "main-thread stall while editing (after keyboard warm-up): \(report)")
    }

    private func run(skin: String) {
        app = XCUIApplication()
        var args = [
            "-uiTesting", "-uiTestRealIcon",
            "-AppleLanguages", isTaiwan ? "(zh-Hant-TW)" : "(zh-Hant-HK)",
            "-AppleLocale", isTaiwan ? "zh_TW" : "zh_HK",
            "-skin", skin,
        ]
        if !realAds { args.append("-uiTestAds") }
        app.launchArguments = args
        app.launch()
        dismissSystemAlerts(wait: 12)
        let tag = "\(isTaiwan ? "DLE" : "HK")-HANG-\(skin)\(realAds ? "-demoad" : "")"

        // Give the SDK banner time to load (TestFlight / CI use official demo units).
        settle(realAds ? 6 : 1)
        tap("home.newSession")
        let names = ["小明", "阿強", "小美", "志明"]
        for (index, name) in names.enumerated() {
            let field = element("setup.name.\(index)")
            timed("focus name \(index)") { field.tap() }
            dismissSystemAlerts(wait: 0.5)
            timed("type name \(index)") { field.typeText(name + "\n") }
        }
        tap("setup.start")
        element("scoreboard.addRound")
        settle(realAds ? 5 : 1)

        for round in 1...4 {
            tap("scoreboard.addRound")
            element("entry.title")
            settle(realAds ? 4 : 0.5)
            enterRound(round)
            snap("\(tag)-round\(round)")
            tap("result.next")
            element("scoreboard.addRound")
            settle(realAds ? 3 : 0.5)
            assertResponsive("after round \(round)")
        }

        // Settings → switch skin twice, staying on screen ~3 s after each switch.
        tap("nav.home")
        tap("home.settings")
        element("settings.done")
        settle(realAds ? 4 : 1)
        let other = skin == "classic" ? "ledger" : "classic"
        for target in [other, skin, other] {
            tap("settings.skin.\(target)")
            dismissSystemAlerts(wait: 1)
            settle(3)
            dismissIconAlert()
            assertResponsive("after skin → \(target)")
            snap("\(tag)-skin-\(target)")
        }
        tap("settings.done")
        tap("home.continue")
        element("scoreboard.addRound")
        tap("scoreboard.addRound")
        element("entry.title")
        settle(realAds ? 4 : 0.5)
        enterRound(5)
        snap("\(tag)-round5")
        assertResponsive("end")
    }

    private func enterRound(_ round: Int) {
        if isTaiwan {
            for key in ["pad.win", "pad.10", "pad.13", "pad.5"] { tap(key) }
            tap("entry.confirm")
        } else {
            let sets = [["pad.win", "pad.5", "pad.9", "pad.13"], ["pad.2", "pad.win", "pad.11", "pad.4"]]
            for key in sets[round % 2] { tap(key) }
        }
        element("result.title")
    }

    // MARK: - Helpers

    private func timed(_ step: String, budget: TimeInterval? = 8, _ body: () -> Void) {
        let start = Date()
        body()
        let elapsed = Date().timeIntervalSince(start)
        timings.append(String(format: "%6.2fs  %@", elapsed, step))
        XCTAssertEqual(app.state, .runningForeground, "app not running after: \(step)")
        if let budget {
            // On CI, 8 s step budgets (type-name, skin-switch taps, probes) are
            // record-only under HANG_CI_RECORD_ONLY. Still fail at 20 s so a
            // real hang is caught (Kenny: ignore CI hang-test time limits).
            let failLimit: TimeInterval = ciRecordOnly ? 20 : budget
            if ciRecordOnly && elapsed >= budget {
                print("HANG_STEP_CI_RECORD_ONLY step=\(step) elapsed=\(elapsed)s softLimit=\(budget)s failLimit=\(failLimit)s")
            }
            XCTAssertLessThan(elapsed, failLimit, "UI hang: \(step) took \(elapsed)s")
        }
    }

    /// First-keyboard dismiss on a fresh CI simulator can miss focus after the
    /// focus tap. Re-tap if needed, dismiss via the return key or a tap away,
    /// wait for the keyboard to go, and never fail the test here so later
    /// stalls are still measured.
    private func dismissKeyboardWarmUp(from field: XCUIElement) {
        let keyboard = app.keyboards.firstMatch
        if !hasKeyboardFocus(field, timeout: 8) {
            print("HANG_WARMUP_REFOCUS setup.name.0 has no keyboard focus; retapping")
            field.tap()
            _ = hasKeyboardFocus(field, timeout: 8)
        }
        _ = waitForPredicate(NSPredicate(format: "exists == true"), on: keyboard, timeout: 8)

        if keyboard.exists {
            let returnCandidates = [
                keyboard.buttons["Return"].firstMatch,
                keyboard.buttons["return"].firstMatch,
                keyboard.keys["Return"].firstMatch,
                keyboard.keys["return"].firstMatch,
                keyboard.buttons["Done"].firstMatch,
                keyboard.buttons["完成"].firstMatch,
            ]
            if let hit = returnCandidates.first(where: { $0.exists && $0.isHittable }) {
                print("HANG_WARMUP_DISMISS tapping keyboard return/done")
                hit.tap()
            } else if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true {
                print("HANG_WARMUP_DISMISS typeText newline (field has focus)")
                field.typeText("\n")
            } else {
                print("HANG_WARMUP_DISMISS tapping away; field still has no focus")
                let hint = app.descendants(matching: .any)["setup.namesHint"].firstMatch
                if hint.exists {
                    hint.tap()
                } else {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
                }
            }
        } else {
            print("HANG_WARMUP_DISMISS no keyboard visible after focus")
        }

        if waitForPredicate(NSPredicate(format: "exists == false"), on: keyboard, timeout: 8) {
            print("HANG_WARMUP_DISMISS keyboard gone")
        } else {
            print("HANG_WARMUP_DISMISS keyboard still present; continuing")
        }
    }

    private func hasKeyboardFocus(_ field: XCUIElement, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (field.value(forKey: "hasKeyboardFocus") as? Bool) == true { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return false
    }

    private func waitForPredicate(_ predicate: NSPredicate, on element: XCUIElement, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Parses `events=4408e,717e,1627` from the detector report: `e` marks a stall while editing.
    private static func events(in report: String) -> [(ms: Int, editing: Bool)] {
        guard let part = report.split(separator: " ").first(where: { $0.hasPrefix("events=") }) else { return [] }
        return part.dropFirst("events=".count).split(separator: ",").compactMap { item in
            let editing = item.hasSuffix("e")
            guard let ms = Int(editing ? item.dropLast() : item[...]) else { return nil }
            return (ms, editing)
        }
    }

    private static func intValue(_ key: String, in report: String) -> Int? {
        let parts = report.split(separator: " ")
        guard let part = parts.first(where: { $0.hasPrefix(key + "=") }) else { return nil }
        return Int(part.dropFirst(key.count + 1))
    }

    private func assertResponsive(_ step: String) {
        // Probe: reading the hierarchy needs an idle main thread.
        timed("probe \(step)") { _ = app.descendants(matching: .any).count }
    }

    private func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func dismissSystemAlerts(wait: TimeInterval) {
        guard realAds else { return }
        // `-uiTesting` skips the ATT prompt, so do not wait 12 s (or snapshot the
        // hierarchy on every miss). A short check still clears a leftover alert.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for label in ["Ask App Not to Track", "要求 App 不要追蹤", "Allow", "允許"] {
            let button = springboard.buttons[label]
            if button.waitForExistence(timeout: min(wait, 1)) {
                button.tap()
                return
            }
        }
    }

    /// iOS "You have changed the icon" alert.
    private func dismissIconAlert() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let ok = springboard.alerts.buttons.firstMatch
        if ok.exists { ok.tap() }
        let appAlert = app.alerts.buttons.firstMatch
        if appAlert.exists { appAlert.tap() }
    }

    @discardableResult
    private func element(_ id: String, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "missing \(id) (app state \(app.state.rawValue))", file: file, line: line)
        return element
    }

    /// Tap 新開一場 / 開新牌局 and wait for the name-entry sheet. Retries once if
    /// the first synthetic tap does not open it.
    private func openNameEntryFromHome(budget: TimeInterval? = 8, file: StaticString = #filePath, line: UInt = #line) {
        let ctaButton = app.buttons["home.newSession"].firstMatch
        let cta = ctaButton.waitForExistence(timeout: 2) ? ctaButton : element("home.newSession", file: file, line: line)
        let deadline = Date().addingTimeInterval(10)
        while !cta.isHittable && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        timed("tap home.newSession", budget: budget) { tapCTA(cta) }
        let field = app.descendants(matching: .any)["setup.name.0"].firstMatch
        if !field.waitForExistence(timeout: 5) {
            timed("retry tap home.newSession", budget: budget) { tapCTA(cta) }
        }
        XCTAssertTrue(field.waitForExistence(timeout: 30), "missing setup.name.0 (app state \(app.state.rawValue))", file: file, line: line)
    }

    private func tapCTA(_ cta: XCUIElement) {
        let frame = cta.frame
        if frame.height > 100, frame.height > 0 {
            // Combined cluster frame: the 60 pt CTA sits at the bottom.
            let dy = min(1, max(0, (frame.height - 30) / frame.height))
            cta.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: dy)).tap()
        } else {
            cta.tap()
        }
    }

    private func tap(_ id: String, budget: TimeInterval? = 8, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(id, file: file, line: line)
        let deadline = Date().addingTimeInterval(10)
        while !target.isHittable && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        timed("tap \(id)", budget: budget) { target.tap() }
    }

    private func snap(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
