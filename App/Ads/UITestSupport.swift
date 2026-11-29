import SwiftUI
import UIKit

/// Launch switches used by the XCUITest target (`Big2UITests`). None of them are set in normal use.
///
/// - `-uiTesting`: start from empty data and use the stub store so 移除廣告 works without StoreKit.
/// - `-uiTestAds` (`AdConfig.usesStubAds`): no Unity Ads SDK / ATT at all; the
///   placeholder banner (`banner`) is used.
enum UITestSupport {
    static var isActive: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiTesting")
    }

    /// `-uiTestKnownNames A,B,C,D` seeds the 快速填入 list on a fresh `-uiTesting` launch
    /// so screenshot tests can open 管理快速填入名稱 without playing a game first.
    static var seededKnownNames: [String]? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-uiTestKnownNames"),
              args.indices.contains(index + 1) else { return nil }
        let names = args[index + 1]
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return names.isEmpty ? nil : names
    }

    /// Regular `-uiTesting` keeps the static placeholder so XCUITest idle is not held
    /// by a test-ad web view. `-uiTestLiveBanner` mounts the real Unity banner so the
    /// hang probe can measure main-thread stalls with a filled live banner.
    static var showsLiveBanner: Bool {
        !isActive || ProcessInfo.processInfo.arguments.contains("-uiTestLiveBanner")
    }
}

/// `[Ads]` log lines. Always NSLog'd; under `-uiTesting` the last lines are also exposed on a
/// hidden 1 pt element (`ads.diagnostics`) so UI tests can attach them to the result bundle
/// (the app's own console is not in the xcodebuild log).
@MainActor
final class AdsDiagnostics: ObservableObject {
    static let shared = AdsDiagnostics()
    @Published private(set) var text = "start"
    private var lines: [String] = []

    nonisolated static func log(_ message: String) {
        NSLog("[Ads] %@", message)
        Task { @MainActor in shared.append(message) }
    }

    /// Last log lines, newest last. Always kept (not only under `-uiTesting`) so a
    /// TestFlight install can show them in the hidden 購買紀錄 (debug) screen.
    var exportText: String { lines.joined(separator: "\n") }

    private func append(_ message: String) {
        lines.append(message)
        if lines.count > 40 { lines.removeFirst(lines.count - 40) }
        text = lines.joined(separator: " | ")
    }
}

/// Hidden probe for `AdsDiagnostics` (UI tests only).
struct AdsDiagnosticsAnchor: View {
    @ObservedObject private var diagnostics = AdsDiagnostics.shared

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityIdentifier("ads.diagnostics")
            .accessibilityLabel(diagnostics.text)
            .accessibilityValue(diagnostics.text)
            .allowsHitTesting(false)
    }
}
