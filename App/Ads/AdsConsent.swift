import SwiftUI
import UIKit
import AppTrackingTransparency
import UnityAds
import AppCore

/// Owns the start-up order before any ad request:
///
/// 1. Apple's App Tracking Transparency prompt (`NSUserTrackingUsageDescription`), shown once,
///    only while the app is frontmost,
/// 2. then `UnityAds.initialize` with this app's Game ID – nothing loads before this point.
///
/// Unity reads the ATT status itself; when tracking is declined it gets no IDFA. Unity
/// `testMode` stays on unless this is a verified App Store install (`AdConfig.selection`).
/// Never runs when ads are removed or under `-uiTestAds`. Under `-uiTesting` with the
/// real SDK, the ATT prompt is skipped so `app.launch()` is not blocked by a system
/// dialog; the SDK still starts in test mode.
@MainActor
final class AdsRuntime: ObservableObject {
    static let shared = AdsRuntime()

    /// `true` once ATT is done and `UnityAds.initialize` has completed; ads load only then.
    @Published private(set) var isReady = false

    private var started = false
    private var readyActions: [() -> Void] = []

    private init() {}

    /// Runs `action` as soon as ads may be requested (immediately if they already may).
    func whenReady(_ action: @escaping () -> Void) {
        if isReady { action() } else { readyActions.append(action) }
    }

    func start() async {
        guard !started, !AdConfig.usesStubAds else { return }
        started = true
        AdsDiagnostics.log("start")

        // Resolve TestFlight vs App Store first, so test mode is known before initialize.
        // Debug / simulator resolve instantly.
        if UITestSupport.isActive {
            // Hang tests launch with `-uiTesting` and the real SDK. The ATT prompt during
            // `app.launch()` leaves XCUITest waiting, so skip it only in UI tests.
            await AdConfig.resolveInstallContext()
        } else {
            await Self.waitUntilAppIsActive()
            async let storeResolution: Void = AdConfig.resolveInstallContext()
            // ATT strictly before the first ad request, and only while the app is frontmost.
            _ = await Self.requestTrackingAuthorization()
            await storeResolution
        }

        AdsDiagnostics.log("selection=\(AdConfig.selection)")
        guard AdConfig.selection != .undetermined else {
            AdsDiagnostics.log("Install source could not be determined; not requesting ads this launch.")
            return
        }
        let gameID = AdConfig.gameID
        guard !gameID.isEmpty else {
            AdsDiagnostics.log("UnityGameID missing from Info.plist; no ads.")
            return
        }
        let testMode = AdConfig.isUsingTestAds
        AdsDiagnostics.log("Initializing Unity Ads \(UnityAds.getVersion()) game \(gameID) testMode=\(testMode) supported=\(UnityAds.isSupported()) banner=\(AdConfig.bannerPlacementID) interstitial=\(AdConfig.interstitialPlacementID)")
        guard await Self.initializeUnity(gameID: gameID, testMode: testMode) else { return }
        SharedBannerController.shared.prepare()
        isReady = true
        let actions = readyActions
        readyActions.removeAll()
        actions.forEach { $0() }
    }

    /// `UnityAds.initialize` with a completion (4.22 API). Returns `false` on failure; the app
    /// then simply shows no ads this launch.
    private static func initializeUnity(gameID: String, testMode: Bool) async -> Bool {
        if UnityAds.isInitialized() { return true }
        let configuration = UADSInitializationConfigurationBuilder(gameId: gameID)
            .with(testMode: testMode)
            .build()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            UnityAds.initialize(configuration) { error in
                if let error {
                    AdsDiagnostics.log("Unity Ads initialization failed (\(error.code)): \(error.message)")
                    continuation.resume(returning: false)
                } else {
                    AdsDiagnostics.log("Unity Ads initialized")
                    continuation.resume(returning: true)
                }
            }
        }
    }

    private static func requestTrackingAuthorization() async -> ATTrackingManager.AuthorizationStatus {
        let current = ATTrackingManager.trackingAuthorizationStatus
        guard current == .notDetermined else { return current }
        // ATT is ignored while another presentation is animating or the app is not active.
        try? await Task.sleep(nanoseconds: 600_000_000)
        await waitUntilAppIsActive()
        return await ATTrackingManager.requestTrackingAuthorization()
    }

    private static func waitUntilAppIsActive() async {
        while UIApplication.shared.applicationState != .active {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        var controller = scene?.windows.first(where: \.isKeyWindow)?.rootViewController
            ?? scene?.windows.first?.rootViewController
        while let presented = controller?.presentedViewController, !presented.isBeingDismissed {
            controller = presented
        }
        return controller
    }
}
