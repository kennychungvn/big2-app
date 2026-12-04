import Foundation

/// Unity Ads identifiers that are the same for both apps.
/// Game IDs are per app and live in each Info.plist (`UnityGameID`).
/// Placement IDs are the Ad Units Unity's dashboard creates for each project.
/// On 2026-11-30 Kenny approved creating a Banner placement for both games
/// 800457965 and 800457968. Unity auto-assigned the id `BP_Banner_iOS` (the
/// dashboard does not let you rename it). The earlier name `Automatic_Banner`
/// returned 52100 "No ad fill" because no placement existed until then. The
/// still-older `Banner_iOS` name returned 52102 "Placement not found".
/// Interstitials were removed in 2.1 r3.
public enum UnityAdsPlacements: Sendable {
    public static let banner = "BP_Banner_iOS"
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
