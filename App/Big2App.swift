import SwiftUI
import AppCore
#if !TAIWAN
import FirebaseCore
import FirebaseCrashlytics
#endif

@main
struct Big2App: App {
    @StateObject private var viewModel: AppViewModel

    init() {
        Self.configureCrashlytics()
        _viewModel = StateObject(wrappedValue: Self.makeViewModel())
    }

    var body: some Scene {
        WindowGroup {
            SkinnedRoot()
                .environmentObject(viewModel)
                .environment(\.locale, viewModel.region.locale)
                .task {
                    // ATT → UnityAds.initialize. Skipped once ads are removed and
                    // under -uiTestAds (UI tests keep the placeholder banner / stub interstitial).
                    guard !viewModel.model.data.adsRemoved else { return }
                    await AdsRuntime.shared.start()
                }
        }
    }

    /// Firebase is used for Crashlytics only (Analytics is not linked and is disabled in
    /// Info.plist / GoogleService-Info.plist). Crash reports are collected in Release builds
    /// (TestFlight / App Store); Debug builds do not send them.
    private static func configureCrashlytics() {
        #if TAIWAN
        // TODO: add a Firebase/Crashlytics app for 大老二計分 once Kenny creates it.
        // Do not reuse the 鋤大D GoogleService-Info.plist.
        return
        #else
        guard Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else { return }
        FirebaseApp.configure()
        #if DEBUG
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(false)
        #else
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)
        #endif
        #endif
    }

    @MainActor
    private static func makeViewModel() -> AppViewModel {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Big2", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let fileURL = support.appendingPathComponent("app-data.json")
        let ads: AdManaging = AdConfig.usesStubAds
            ? UITestInterstitialAdManager() as AdManaging
            : UnityAdManager() as AdManaging
        if UITestSupport.isActive {
            try? FileManager.default.removeItem(at: fileURL)
            ScoreConversion.clearPersistedMultiplier()
            SkinPreferences.resetForUITests()
            let viewModel = AppViewModel(
                store: JSONFileStore(fileURL: fileURL),
                ads: ads,
                shop: StubStoreManager()
            )
            if let names = UITestSupport.seededKnownNames {
                viewModel.model.data.knownPlayerNames = names
                viewModel.persist()
            }
            return viewModel
        }
        SkinPreferences.clearLegacyKeys()
        let shop = StoreKitStoreManager()
        let viewModel = AppViewModel(
            store: JSONFileStore(fileURL: fileURL),
            ads: ads,
            shop: shop
        )
        shop.onEntitlementChange = { [weak viewModel] entitled in
            viewModel?.applyStoreEntitlement(entitled)
        }
        return viewModel
    }
}

/// Resolves the active skin into the `Theme` every view reads. Each skin has one fixed
/// look (經典 dark, Ledger light); system dark mode is ignored. The scheme is forced on
/// the SwiftUI tree and on every UIWindow, so the status bar, sheets, keyboards and
/// system alerts match the skin too.
struct SkinnedRoot: View {
    @EnvironmentObject private var vm: AppViewModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let theme = Theme.make(skin: vm.skin)
        RootView()
            .environment(\.appTheme, theme)
            .preferredColorScheme(theme.colorScheme)
            .onAppear {
                SkinWindowStyle.apply(vm.skin)
                AppIconSwitcher.apply(vm.skin)
                MainThreadHangDetector.shared.start()
            }
            .onChange(of: vm.skin) { SkinWindowStyle.apply($0) }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    SkinWindowStyle.apply(vm.skin)
                    AppIconSwitcher.apply(vm.skin)
                }
            }
            .overlay(alignment: .topLeading) {
                if MainThreadHangDetector.isEnabled {
                    HangDetectorReportAnchor()
                }
            }
            .overlay(alignment: .topTrailing) {
                if UITestSupport.isActive {
                    AdsDiagnosticsAnchor()
                }
            }
    }
}

/// Hidden 1 pt anchor so HangUITests can read the main-thread stall report
/// without adding visible UI. Only mounted under `-uiTestHangDetector`.
private struct HangDetectorReportAnchor: View {
    @ObservedObject private var detector = MainThreadHangDetector.shared

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityIdentifier("hangDetector.report")
            .accessibilityLabel(detector.report)
            .accessibilityValue(detector.report)
            .allowsHitTesting(false)
    }
}
