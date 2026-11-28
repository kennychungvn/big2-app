import Foundation

/// Unity Ads identifiers that are the same for both apps.
/// Game IDs are per app and live in each Info.plist (`UnityGameID`).
/// Placement IDs are Unity's defaults for a new iOS project (`Banner_iOS`, `Interstitial_iOS`);
/// confirm them on the Unity Monetization dashboard (Ad Units) before an App Store release.
public enum UnityAdsPlacements: Sendable {
    public static let banner = "Banner_iOS"
    public static let interstitial = "Interstitial_iOS"
}

/// `AppTransaction.environment` (or the equivalent StoreKit value) when it has been read.
public enum AdStoreEnvironment: String, Equatable, Sendable {
    case production
    case sandbox
    case xcode
}

/// Everything the selector needs to tell an App Store install from every other build.
public struct AdInstallContext: Equatable, Sendable {
    public var isDebugBuild: Bool
    public var isSimulator: Bool
    /// `true` when `embedded.mobileprovision` is in the bundle (dev / Ad Hoc / Enterprise).
    /// App Store and TestFlight strip this file.
    public var hasEmbeddedMobileProvision: Bool
    /// Last path component of `Bundle.main.appStoreReceiptURL`, typically `sandboxReceipt`
    /// (TestFlight) or `receipt` (App Store). `nil` when the file is missing.
    public var receiptFileName: String?
    /// StoreKit 2 environment once read. `nil` if it has not been read or is unavailable.
    public var storeEnvironment: AdStoreEnvironment?

    public init(
        isDebugBuild: Bool,
        isSimulator: Bool,
        hasEmbeddedMobileProvision: Bool,
        receiptFileName: String?,
        storeEnvironment: AdStoreEnvironment?
    ) {
        self.isDebugBuild = isDebugBuild
        self.isSimulator = isSimulator
        self.hasEmbeddedMobileProvision = hasEmbeddedMobileProvision
        self.receiptFileName = receiptFileName
        self.storeEnvironment = storeEnvironment
    }
}

/// Whether this install may request live ads.
public enum AdUnitSelection: Equatable, Sendable {
    /// Unity Ads test mode (test creatives only, no revenue, safe to tap).
    case demo
    /// Live Unity Ads. Only for a verified App Store production install.
    case production
    /// Not enough evidence to tell TestFlight from the App Store. Do not request ads.
    case undetermined

    /// `true` unless this is a verified App Store install: Unity `testMode` stays on in
    /// Debug, the simulator, dev / Ad Hoc and TestFlight, so nobody can tap a live ad.
    public var isTestMode: Bool { self != .production }

    /// Live ads only when this install is positively identified as App Store.
    ///
    /// Debug, simulator, `embedded.mobileprovision`, a `sandboxReceipt`, and sandbox / Xcode
    /// StoreKit environments always select test mode. Those signals cannot appear on an
    /// App Store install, so an App Store build cannot fall through to test ads by accident.
    ///
    /// When StoreKit reports `.production`, that wins even if the receipt file is missing
    /// (the receipt path is deprecated in iOS 18). A `receipt` file without a conflicting
    /// sandbox or dev signal also selects production. If neither StoreKit nor the receipt
    /// can decide, the result is `.undetermined` and the app must not request ads.
    public static func select(in context: AdInstallContext) -> AdUnitSelection {
        if context.isDebugBuild || context.isSimulator || context.hasEmbeddedMobileProvision {
            return .demo
        }
        switch context.storeEnvironment {
        case .production:
            return .production
        case .sandbox, .xcode:
            return .demo
        case nil:
            break
        }
        switch context.receiptFileName {
        case "sandboxReceipt":
            return .demo
        case "receipt":
            return .production
        default:
            return .undetermined
        }
    }
}
