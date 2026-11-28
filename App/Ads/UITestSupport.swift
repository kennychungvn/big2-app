import SwiftUI
import UIKit
import AppCore

/// Launch switches used by the XCUITest target (`Big2UITests`). None of them are set in normal use.
///
/// - `-uiTesting`: start from empty data and use the stub store so 移除廣告 works without StoreKit.
/// - `-uiTestAds` (`AdConfig.usesStubAds`): no Unity Ads SDK / ATT at all; the
///   placeholder banner (`banner`) and the dismissible stand-in interstitial below are used.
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

/// Full-screen stand-in for a Unity Ads interstitial so UI tests can see and close it.
@MainActor
final class UITestInterstitialAdManager: AdManaging {
    var adsRemoved: Bool = false
    var isInterstitialReady: Bool { !adsRemoved }

    func preloadInterstitial() {}

    func showInterstitialIfReady() async -> Bool {
        guard !adsRemoved, let presenter = Self.topViewController() else { return false }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var host: UIHostingController<InterstitialStubView>?
            let view = InterstitialStubView {
                host?.dismiss(animated: false) { continuation.resume() }
            }
            host = UIHostingController(rootView: view)
            host?.modalPresentationStyle = .fullScreen
            presenter.present(host!, animated: false)
        }
        return true
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var controller = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}

struct InterstitialStubView: View {
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(white: 0.9).ignoresSafeArea()
            Text("全版廣告（測試）")
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("interstitial.title")
            Button(action: onClose) {
                Text("✕")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 44, height: 44)
            }
            .accessibilityIdentifier("interstitial.close")
            .padding(16)
        }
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

    private func append(_ message: String) {
        guard UITestSupport.isActive else { return }
        lines.append(message)
        if lines.count > 30 { lines.removeFirst(lines.count - 30) }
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
