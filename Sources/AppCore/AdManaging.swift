import Foundation

/// Holds the 移除廣告 flag so the iOS app and tests can share the same store/view-model seam.
/// Banner loading lives in `SharedBannerController` (app target). Interstitials were removed
/// in 2.1 r3 (Kenny, 2026-11-29): Unity's full-screen ads needed two ✕ taps.
@MainActor
public protocol AdManaging: AnyObject {
    var adsRemoved: Bool { get set }
}

/// No-op implementation used in unit tests and as the app's ads seam (banners are separate).
public final class MockAdManager: AdManaging {
    public var adsRemoved: Bool

    public init(adsRemoved: Bool = false) {
        self.adsRemoved = adsRemoved
    }
}
