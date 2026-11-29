import Foundation
import CoreGraphics
import StoreKit
import AppCore

/// Every Unity Ads identifier the app uses. The Game ID is per app and read from Info.plist
/// (`UnityGameID`: HK 鋤大D計分 800457965, TW 大老二計分 800457968), so each target keeps its
/// own value without `#if`. Placement IDs default to `UnityAdsPlacements` (Automatic_*).
///
/// Unity `testMode` is on everywhere except a verified App Store install: Debug, simulator,
/// dev / Ad Hoc and TestFlight builds only ever get Unity test ads (no revenue, safe to tap).
enum AdConfig {
    /// Unity Ads Game ID for this app (Info.plist `UnityGameID`).
    static var gameID: String {
        (Bundle.main.object(forInfoDictionaryKey: "UnityGameID") as? String) ?? ""
    }

    /// Placement (Ad Unit) IDs from the Unity Monetization dashboard. Per app in Info.plist
    /// (`UnityBannerPlacementID`, `UnityInterstitialPlacementID`); `UnityAdsPlacements` otherwise.
    /// CI run 46184771452 used `Banner_iOS` / `Interstitial_iOS` and got 52102 "Placement not
    /// found": the dashboard's Ad Units are `Automatic_Banner` / `Automatic_Interstitial`.
    static var bannerPlacementID: String {
        if let override = uiTestBannerPlacementOverride { return override }
        return infoString("UnityBannerPlacementID") ?? UnityAdsPlacements.banner
    }

    /// Test-only: `-uiTesting -uiTestBannerPlacement Some_Invalid_ID` makes the banner request
    /// fail (no fill), so the placeholder state can be photographed. Ignored in normal use.
    private static var uiTestBannerPlacementOverride: String? {
        guard UITestSupport.isActive else { return nil }
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-uiTestBannerPlacement"),
              args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    static var interstitialPlacementID: String {
        infoString("UnityInterstitialPlacementID") ?? UnityAdsPlacements.interstitial
    }

    private static func infoString(_ key: String) -> String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return value
    }

    /// Unity's standard banner size; the reserved slot is 60 pt (50 pt ad + 5 pt padding).
    static let bannerSize = CGSize(width: 320, height: 50)

    // MARK: Resolved ids

    private static var resolvedStoreEnvironment: AdStoreEnvironment?
    private static var didResolveStoreEnvironment = false

    static var installContext: AdInstallContext {
        AdInstallContext(
            isDebugBuild: isDebugBuild,
            isSimulator: isSimulator,
            hasEmbeddedMobileProvision: hasEmbeddedMobileProvision,
            receiptFileName: receiptFileName,
            storeEnvironment: resolvedStoreEnvironment
        )
    }

    static var selection: AdUnitSelection {
        AdUnitSelection.select(in: installContext)
    }

    /// Unity test mode in Debug, simulator, dev / Ad Hoc, and TestFlight; live ads only
    /// in a verified App Store build.
    static var isUsingTestAds: Bool { selection.isTestMode }

    /// True when the receipt file is the TestFlight / sandbox receipt. Prefer `selection`.
    static var isTestFlightBuild: Bool { receiptFileName == "sandboxReceipt" }

    // MARK: UI tests

    /// `-uiTestAds`: UI tests skip the real SDK and the ATT prompt, and keep the
    /// placeholder banner (`banner`) and the closable stand-in interstitial
    /// (`interstitial.title` / `interstitial.close`).
    static var usesStubAds: Bool {
        ProcessInfo.processInfo.arguments.contains("-uiTestAds")
    }

    // MARK: Install signals

    static var isDebugBuild: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    static var hasEmbeddedMobileProvision: Bool {
        Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil
    }

    static var receiptFileName: String? {
        Bundle.main.appStoreReceiptURL?.lastPathComponent
    }

    /// Reads `AppTransaction.environment` when the sync signals are not already decisive.
    /// Safe to call more than once; the StoreKit result is cached. Times out after 5 s so
    /// a hung StoreKit call cannot block start-up.
    @MainActor
    static func resolveInstallContext() async {
        if AdUnitSelection.select(in: installContext) != .undetermined { return }
        guard !didResolveStoreEnvironment else { return }
        didResolveStoreEnvironment = true
        resolvedStoreEnvironment = await readStoreEnvironment()
    }

    private static func readStoreEnvironment() async -> AdStoreEnvironment? {
        guard #available(iOS 16.0, *) else { return nil }
        return await withTaskGroup(of: AdStoreEnvironment?.self) { group in
            group.addTask {
                do {
                    let result = try await AppTransaction.shared
                    let transaction: AppTransaction
                    switch result {
                    case .verified(let value):
                        transaction = value
                    case .unverified(let value, _):
                        transaction = value
                    }
                    switch transaction.environment {
                    case .production: return .production
                    case .sandbox: return .sandbox
                    case .xcode: return .xcode
                    default: return nil
                    }
                } catch {
                    NSLog("[Ads] AppTransaction unavailable: \(error.localizedDescription)")
                    return nil
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? nil
        }
    }
}
