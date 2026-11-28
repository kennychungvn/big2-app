import UIKit
import UnityAds
import AppCore

/// Production interstitials: Unity Ads `UADSInterstitialAd` on the `Automatic_Interstitial`
/// placement (skippable video / display interstitial), never rewarded.
///
/// When to show one (before rounds 6 / 11 / 16…, on entering 完場, ≥ 3 min apart, never after
/// 移除廣告, never while a round's scores are being typed) is decided by `AppModel` /
/// `AppViewModel`; this class only loads and presents. Nothing loads until `AdsRuntime`
/// has finished ATT + `UnityAds.initialize`.
@MainActor
final class UnityAdManager: NSObject, AdManaging, UADSInterstitialShowDelegate {
    var adsRemoved: Bool = false {
        didSet { if adsRemoved { interstitial = nil } }
    }

    private var interstitial: UADSInterstitialAd?
    private var isLoading = false
    private var waitingForRuntime = false
    private var dismissal: CheckedContinuation<Void, Never>?

    var isInterstitialReady: Bool { !adsRemoved && interstitial != nil }

    func preloadInterstitial() {
        guard !adsRemoved, interstitial == nil, !isLoading else { return }
        guard AdsRuntime.shared.isReady else {
            if !waitingForRuntime {
                waitingForRuntime = true
                AdsRuntime.shared.whenReady { [weak self] in
                    self?.waitingForRuntime = false
                    self?.preloadInterstitial()
                }
            }
            return
        }
        isLoading = true
        AdsDiagnostics.log("Interstitial load requested")
        let configuration = UADSLoadConfigurationBuilder(placementId: AdConfig.interstitialPlacementID).build()
        UADSInterstitialAd.load(configuration) { [weak self] ad, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isLoading = false
                if let error {
                    AdsDiagnostics.log("Interstitial failed to load (\(error.code)): \(error.message)")
                    return
                }
                guard let ad, !self.adsRemoved else { return }
                AdsDiagnostics.log("Interstitial loaded")
                ad.onAdExpired = { [weak self] _ in
                    Task { @MainActor [weak self] in
                        // An expired ad cannot be shown; drop it and load a fresh one.
                        self?.interstitial = nil
                        self?.preloadInterstitial()
                    }
                }
                self.interstitial = ad
            }
        }
    }

    /// Presents a loaded interstitial and returns after the user closes it. Returns `false`
    /// straight away when nothing is loaded, so play never waits on an ad.
    func showInterstitialIfReady() async -> Bool {
        guard !adsRemoved, let ad = interstitial,
              let presenter = AdsRuntime.topViewController() else {
            preloadInterstitial()
            return false
        }
        interstitial = nil
        AdsDiagnostics.log("Interstitial show")
        let configuration = UADSShowConfigurationBuilder()
            .with(viewController: presenter)
            .build()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            dismissal = continuation
            ad.show(configuration, delegate: self)
        }
        preloadInterstitial()
        return true
    }

    // MARK: UADSInterstitialShowDelegate

    nonisolated func showDidStart(_ unityAd: UADSInterstitialAd) {}

    nonisolated func showDidClick(_ unityAd: UADSInterstitialAd) {}

    nonisolated func showDidComplete(_ unityAd: UADSInterstitialAd, with finishState: UADSShowFinishState) {
        Task { @MainActor [weak self] in self?.finishPresentation() }
    }

    nonisolated func showDidFail(_ unityAd: UADSInterstitialAd, error: UnityAdsError) {
        AdsDiagnostics.log("Interstitial failed to show (\(error.code)): \(error.message)")
        Task { @MainActor [weak self] in self?.finishPresentation() }
    }

    private func finishPresentation() {
        dismissal?.resume()
        dismissal = nil
    }
}
