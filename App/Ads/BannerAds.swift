import SwiftUI
import UIKit
import UnityAds
import AppCore

// MARK: - Real Unity Ads banner

/// Unity Ads standard 320×50 banner (`UADSBannerAd`, placement `Automatic_Banner`), centred in the
/// full-width 60 pt band. Loads only after `AdsRuntime` finished ATT + `UnityAds.initialize`.
/// The slot ALWAYS reserves the band's height while ads are on (from the first frame, before
/// the first ad), so nothing above it jumps when an ad arrives. Until an ad is in, the slot
/// shows the static suit placeholder. A failed load keeps the placeholder, never collapses.
/// The slot clips, so the ad never overflows onto bottom buttons.
/// With 移除廣告 bought, `BannerSlot` collapses the 60pt band (220 ms when motion is on).

/// One long-lived banner, loaded once after `UnityAds.initialize`. It lives in a
/// full-screen overlay `UIWindow` (passthrough hits outside the 320×50 ad) so presenting
/// 新開一場 never re-parents the ad view and never starts a second web view (the 2.0 hang
/// fixes). The window is full-screen and the ad is pinned to the *safe-area* bottom:
/// Unity will not render banner content outside the safe area, and a short window sitting
/// in the home-indicator band showed no banner on device in TestFlight 120 (simulator was
/// fine; interstitials, which use a full-screen VC, still showed). Each screen still
/// reserves a 60 pt slot with the suit placeholder until an ad is in; the overlay is
/// hidden on load failure, no-fill, 移除廣告, or the keyboard.
@MainActor
final class SharedBannerController: NSObject, ObservableObject, UADSBannerAdDelegate {
    static let shared = SharedBannerController()

    /// `true` once the banner has PAINTED its first frame (Unity `bannerImpression`, or the
    /// fallback timer below), `false` after a failed load. Until then the suit placeholder is
    /// the only thing visible, so there is no blank white 320×50 box (designer note B6).
    @Published private(set) var hasAd = false

    /// Unity returned a banner view (it may still be painting). Keeps the overlay window up so
    /// the view can render; the view itself is transparent (alpha 0) until `hasAd`.
    private var adLoaded = false
    /// Fallback if Unity never reports the impression: reveal anyway after this long.
    private static let revealFallbackSeconds = 2.5
    private static let revealFadeSeconds = 0.2
    /// Theme `adband` colour, set by `LiveBannerSlotView`. The ad view gets it as its own
    /// background, so even a not-yet-painted web view can never flash white.
    private var adbandColor = UIColor(red: 0.086, green: 0.094, blue: 0.114, alpha: 1)

    private var bannerAd: UADSBannerAd?
    /// Holds the ad view inside the overlay window (320×50, centred).
    private let container = UIView()
    private var prepared = false
    private var didRequestLoad = false
    private var isLoadInFlight = false
    /// Failed loads retried so far this session (network timeouts, no fill).
    private var failedLoadRetries = 0
    private static let maxFailedLoadRetries = 3
    private var keyboardVisible = false
    private var keyboardObservers: [NSObjectProtocol] = []
    private var overlayWindow: UIWindow?
    private var overlayHidden = false
    /// Name-entry sheet is on screen. No new ad request until it is dismissed.
    private var nameEntryVisible = false

    private static let slotHeight: CGFloat = 60
    private static let verticalPadding: CGFloat = 5

    private override init() {
        super.init()
    }

    /// Call once `UnityAds.initialize` has completed. No-op under `-uiTesting`
    /// unless `-uiTestLiveBanner` is also set, so regular UI tests keep the static
    /// placeholder (824a377).
    func prepare() {
        guard UITestSupport.showsLiveBanner else { return }
        guard !prepared else { return }
        prepared = true
        container.backgroundColor = .clear
        container.clipsToBounds = true
        observeKeyboard()
        installOverlayIfNeeded()
        requestLoadIfAllowed()
    }

    /// Hide the overlay (and its touch target) while ads are removed.
    /// The reserved slot still collapses on its own.
    func setOverlayHidden(_ hidden: Bool) {
        overlayHidden = hidden
        if !hidden {
            installOverlayIfNeeded()
        }
        applyOverlayVisibility()
        if !hidden {
            // Picks up a failed-load retry that came due while ads were hidden.
            requestLoadIfAllowed()
        }
    }

    /// Defer the first load while the keyboard is up so no ad request starts mid-typing.
    /// The overlay window is also hidden while the keyboard is visible: the
    /// banner sits under the keyboard anyway, and laying out its web view
    /// as the keyboard comes up is what stalled DaLaoEr for 25 s on first
    /// name-field focus (run 44897372915, maxEditingMs=25355).
    func setKeyboardVisible(_ visible: Bool) {
        keyboardVisible = visible
        if !visible {
            installOverlayIfNeeded()
            applyOverlayVisibility()
            if !nameEntryVisible {
                requestLoadIfAllowed()
            }
        } else {
            applyOverlayVisibility()
        }
    }

    /// Call from the name-entry sheet's reserved slot. While the sheet is up
    /// there is no new ad request and the banner is not moved. If the first
    /// load has not filled yet, the overlay stays hidden (suit placeholder).
    /// After dismissal the overlay returns and a pending first load may start.
    func setNameEntryVisible(_ visible: Bool) {
        nameEntryVisible = visible
        if !visible {
            installOverlayIfNeeded()
            applyOverlayVisibility()
            requestLoadIfAllowed()
        } else {
            applyOverlayVisibility()
        }
    }

    func requestLoadIfAllowed() {
        guard prepared, !didRequestLoad, !keyboardVisible, !nameEntryVisible else { return }
        didRequestLoad = true
        isLoadInFlight = true
        AdsDiagnostics.log("Banner load requested placement=\(AdConfig.bannerPlacementID) size=\(Int(AdConfig.bannerSize.width))x\(Int(AdConfig.bannerSize.height)) testMode=\(AdConfig.isUsingTestAds)")
        let configuration = UADSBannerLoadConfigurationBuilder(
            placementId: AdConfig.bannerPlacementID,
            bannerSize: AdConfig.bannerSize,
            delegate: self
        ).build()
        UADSBannerAd.load(configuration) { [weak self] ad, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isLoadInFlight = false
                if let error {
                    AdsDiagnostics.log("Banner failed to load (\(error.code)): \(error.message)")
                    self.hasAd = false
                    // Keep the suit placeholder and retry a few times with back-off
                    // (30 s, 60 s, 120 s). CI run 46190126127 (HK) got a one-off
                    // "Request timed out" and then showed no banner for the whole session.
                    self.scheduleRetryAfterFailure()
                    return
                }
                guard let ad else { return }
                self.attach(ad)
            }
        }
    }

    /// A retry goes through `requestLoadIfAllowed`, so it never starts while the keyboard
    /// or the name-entry sheet is up (it then waits for them to close, as the first load does),
    /// and not while ads are hidden (Remove Ads).
    private func scheduleRetryAfterFailure() {
        guard failedLoadRetries < Self.maxFailedLoadRetries else { return }
        let delay = 30.0 * pow(2.0, Double(failedLoadRetries))
        failedLoadRetries += 1
        AdsDiagnostics.log("Banner retry \(failedLoadRetries) in \(Int(delay)) s")
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, self.bannerAd == nil, !self.isLoadInFlight else { return }
            self.didRequestLoad = false
            guard !self.overlayHidden else { return }
            self.requestLoadIfAllowed()
        }
    }

    private func attach(_ ad: UADSBannerAd) {
        bannerAd?.view.removeFromSuperview()
        bannerAd = ad
        ad.onAdExpired = { [weak self] _ in
            Task { @MainActor [weak self] in self?.bannerExpired() }
        }
        let view = ad.view
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            view.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            view.widthAnchor.constraint(equalToConstant: AdConfig.bannerSize.width),
            view.heightAnchor.constraint(equalToConstant: AdConfig.bannerSize.height),
        ])
        AdsDiagnostics.log("Banner received ad (waiting for first render)")
        styleAdView(view)
        view.alpha = 0
        view.isUserInteractionEnabled = false
        adLoaded = true
        // Window up (the view must be on screen to render), view transparent: the suit
        // placeholder under it stays visible until the first render.
        if !keyboardVisible {
            installOverlayIfNeeded()
        }
        applyOverlayVisibility()
        let id = ObjectIdentifier(ad)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.revealFallbackSeconds * 1_000_000_000))
            self?.revealIfCurrent(id, reason: "fallback timer")
        }
    }

    /// Adband background on the ad view and its web view layers (never white behind the creative).
    private func styleAdView(_ view: UIView) {
        view.backgroundColor = adbandColor
        view.isOpaque = true
        for subview in view.subviews {
            subview.backgroundColor = adbandColor
            (subview as? UIScrollView)?.backgroundColor = adbandColor
        }
    }

    func setAdbandColor(_ color: UIColor) {
        adbandColor = color
        if let view = bannerAd?.view { styleAdView(view) }
    }

    /// First render of the current banner: show it (200 ms alpha fade only when motion is on,
    /// instant with Reduce Motion or app motion off). No layout change, the slot is fixed.
    private func revealIfCurrent(_ id: ObjectIdentifier, reason: String) {
        guard let ad = bannerAd, ObjectIdentifier(ad) == id, adLoaded, !hasAd else { return }
        AdsDiagnostics.log("Banner revealed (\(reason))")
        hasAd = true
        let view = ad.view
        view.isUserInteractionEnabled = true
        if MotionSettings.enabled, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: Self.revealFadeSeconds, delay: 0, options: [.curveEaseOut]) {
                view.alpha = 1
            }
        } else {
            view.alpha = 1
        }
    }

    /// An expired banner is removed and replaced once (when typing is not in progress).
    private func bannerExpired() {
        bannerAd?.view.removeFromSuperview()
        bannerAd = nil
        adLoaded = false
        hasAd = false
        applyOverlayVisibility()
        didRequestLoad = false
        requestLoadIfAllowed()
    }

    /// Hide the overlay for 移除廣告, while the keyboard is up,
    /// or while a load has not yet returned a banner view.
    private var shouldHideOverlay: Bool {
        overlayHidden || keyboardVisible || !adLoaded
    }

    private func applyOverlayVisibility() {
        overlayWindow?.isHidden = shouldHideOverlay
    }

    private func installOverlayIfNeeded() {
        guard UITestSupport.showsLiveBanner, prepared else { return }
        if overlayWindow != nil {
            applyOverlayVisibility()
            return
        }
        guard let scene = Self.activeWindowScene() else {
            AdsDiagnostics.log("Banner overlay: no window scene yet; retrying")
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                self?.installOverlayIfNeeded()
            }
            return
        }
        let screen = scene.coordinateSpace.bounds
        // Full-screen window: Unity does not render banners outside the safe area.
        // TestFlight 120 used a short window in the home-indicator band; the banner
        // never appeared on a real iPhone, while the same code filled on the simulator.
        let window = BannerOverlayWindow(windowScene: scene)
        window.frame = screen
        // Above sheets in the main window, below alerts and the keyboard.
        window.windowLevel = UIWindow.Level.alert - 1
        window.backgroundColor = .clear
        window.isOpaque = false
        let host = UIViewController()
        let passthrough = BannerPassthroughView()
        passthrough.backgroundColor = .clear
        host.view = passthrough
        window.rootViewController = host
        container.translatesAutoresizingMaskIntoConstraints = false
        host.view.addSubview(container)
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            container.bottomAnchor.constraint(
                equalTo: host.view.safeAreaLayoutGuide.bottomAnchor,
                constant: -Self.verticalPadding
            ),
            container.heightAnchor.constraint(equalToConstant: Self.slotHeight - Self.verticalPadding * 2),
        ])
        overlayWindow = window
        applyOverlayVisibility()
        AdsDiagnostics.log("Banner overlay window installed frame=\(Int(screen.width))x\(Int(screen.height))")
    }

    private func observeKeyboard() {
        guard keyboardObservers.isEmpty else { return }
        let center = NotificationCenter.default
        keyboardObservers.append(center.addObserver(
            forName: UIResponder.keyboardWillShowNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.setKeyboardVisible(true)
            }
        })
        keyboardObservers.append(center.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.setKeyboardVisible(false)
            }
        })
    }

    private static func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    }

    // MARK: UADSBannerAdDelegate

    nonisolated func bannerImpression(_ banner: UADSBannerAd) {
        let id = ObjectIdentifier(banner)
        Task { @MainActor [weak self] in
            self?.revealIfCurrent(id, reason: "impression")
        }
    }

    nonisolated func bannerDidClick(_ banner: UADSBannerAd) {}

    nonisolated func bannerDidFailShow(_ banner: UADSBannerAd, error: UnityAdsError) {
        AdsDiagnostics.log("Banner failed to show (\(error.code)): \(error.message)")
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.adLoaded = false
            self.hasAd = false
            self.applyOverlayVisibility()
        }
    }
}

/// Clear window root: touches outside the banner container fall through to the app window.
private final class BannerPassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        return result === self ? nil : result
    }
}

/// A full-screen overlay whose empty area must not steal taps. UIWindow.hitTest
/// returns the window itself when the root view returns nil, which blocked
/// 開新牌局 / 入今局 in stills run 46277361085 after the banner filled.
private final class BannerOverlayWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        if hit === self || hit === rootViewController?.view { return nil }
        // The container is full-width; only the 320×50 ad (and its subviews) should take taps.
        if let container = rootViewController?.view.subviews.first, hit === container {
            return nil
        }
        return hit
    }
}

/// Which 60 pt slot this screen should reserve. Visual layout is the same
/// for all cases: reserved height, suit placeholder until an ad is in.
/// The live Unity banner is not hosted in the slot; it lives in the overlay window.
enum BannerSlotKind {
    /// Suit placeholder only.
    case placeholder
    /// Home / Settings / scoreboard reserved slot.
    case shared
    /// Name-entry sheet reserved slot (exposes `banner.sheet` for hang tests).
    case sheet
}

struct LiveBannerSlotView: View {
    var kind: BannerSlotKind = .shared
    @ObservedObject private var sharedBanner = SharedBannerController.shared
    @Environment(\.appTheme) private var theme

    // Build 79 hang fix: back to the 1.0.2 slot (which never froze on device): a static
    // placeholder under the ad, one opacity fade when an ad arrives. No loading shimmer,
    // no per-state animations. The live banner is in the overlay window, not here,
    // so opening a sheet never re-parents its web view.
    var body: some View {
        ZStack {
            BannerSlotBackground()
            if kind == .sheet || kind == .shared {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityIdentifier(kind == .sheet ? "banner.sheet" : "banner.home")
                    .accessibilityLabel(sharedBanner.hasAd ? "filled" : "placeholder")
                    .accessibilityValue(sharedBanner.hasAd ? "filled" : "placeholder")
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: AdConfig.bannerSize.height, alignment: .top)
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("banner")
        .onAppear { sharedBanner.setAdbandColor(UIColor(Color(theme.adband))) }
        .onChange(of: theme.adband) { sharedBanner.setAdbandColor(UIColor(Color($0))) }
    }
}

/// What the reserved banner slot shows before (or between) ads (HANDOFF §3a): a quiet row
/// of suits ♠♥♣♦ on `adband`, low contrast and with no text, so it never reads as an ad.
/// Not interactive, hidden from VoiceOver.
struct BannerSlotBackground: View {
    @Environment(\.appTheme) private var theme

    var body: some View {
        ZStack {
            Color(theme.adband)
            SuitPatternRow()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// ♠♥♣♦ repeating from the left: 15pt glyphs on a 25pt pitch, whole suits only, centred with
/// ≥ 12pt margins.
///
/// Build 77 / 79 freezes (入名, 入分, 切換外觀: screen stuck for seconds, then iOS killed the
/// app): every screen, sheet and cover hosts its own ad band, and this row used to animate
/// (77: `TimelineView(.animation)` every frame; 79: GeometryReader + staggered fades +
/// repeating masked shimmer + keyboard observers restarting it). It is now completely
/// static: no state, no GeometryReader, no animation, no notifications.
struct SuitPatternRow: View {
    @Environment(\.appTheme) private var theme

    private static let pitch: CGFloat = 25
    private static let glyph: CGFloat = 15
    private static let symbols = ["suit.spade", "suit.heart", "suit.club", "suit.diamond"]

    /// Whole suits that fit the screen width with ≥ 12pt margins (portrait only).
    private var count: Int {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let width = scenes.first?.screen.bounds.width ?? 375
        return max(0, Int((width - 24) / Self.pitch))
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                suit(index)
                    .frame(width: Self.pitch, height: Self.glyph)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func suit(_ index: Int) -> some View {
        let name = Self.symbols[index % 4]
        let isRed = index % 2 == 1
        Image(systemName: theme.suitOutline ? name : name + ".fill")
            .font(.system(size: Self.glyph, weight: theme.suitOutline ? .light : .regular))
            .foregroundColor(Color(isRed ? theme.suitRed : theme.suitBlack))
    }
}

/// Visible stand-in for the banner used by UI tests (`-uiTestAds`): no SDK, no network.
struct BannerPlaceholderView: View {
    var body: some View {
        BannerSlotBackground()
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .accessibilityHidden(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("廣告橫額位置")
            .accessibilityIdentifier("banner")
    }
}

struct BannerAdContainer: View {
    var adsRemoved: Bool
    var kind: BannerSlotKind = .shared

    var body: some View {
        if adsRemoved {
            EmptyView()
        } else if AdConfig.usesStubAds {
            BannerPlaceholderView()
        } else {
            LiveBannerSlotView(kind: kind)
        }
    }
}

/// The bottom banner band every screen shows, including sheets and full-screen covers.
/// Sheets cover the root slot, so each still reserves the 60pt band. The live
/// banner lives in a window-level overlay aligned with that band, so opening
/// 新開一場 never re-parents a web view and never starts a second ad request.
/// After 移除廣告,
/// the 60pt band collapses to 0 over 220 ms when 動畫效果 is on and Reduce Motion
/// is off; otherwise it collapses instantly.
/// SuitPatternRow stays static — only the slot height animates, once.
struct BannerSlot: View {
    var kind: BannerSlotKind = .shared
    @EnvironmentObject private var vm: AppViewModel
    @Environment(\.appTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 50pt ad + 5pt padding on each side.
    private static let expandedHeight: CGFloat = 60

    @State private var height: CGFloat = BannerSlot.expandedHeight
    @State private var holdsContent = true

    var body: some View {
        ZStack(alignment: .top) {
            if holdsContent {
                // 2.0 ad band: `adband` fill + 1pt `line` hairline. No content animation.
                BannerAdContainer(adsRemoved: false, kind: kind)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(Color(theme.adband).ignoresSafeArea(edges: .bottom))
                    .overlay(alignment: .top) {
                        Rectangle().fill(Color(theme.line)).frame(height: 1)
                    }
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .clipped()
        .onAppear {
            applyAdsRemoved(vm.model.data.adsRemoved, animated: false)
            SharedBannerController.shared.setOverlayHidden(vm.model.data.adsRemoved)
            if kind == .sheet {
                SharedBannerController.shared.setNameEntryVisible(true)
            }
        }
        .onDisappear {
            if kind == .sheet {
                SharedBannerController.shared.setNameEntryVisible(false)
            }
        }
        .onChange(of: vm.model.data.adsRemoved) { removed in
            applyAdsRemoved(removed, animated: true)
            SharedBannerController.shared.setOverlayHidden(removed)
        }
        .onChange(of: height) { newHeight in
            if newHeight < 0.5 { holdsContent = false }
        }
    }

    private func applyAdsRemoved(_ removed: Bool, animated: Bool) {
        if !removed {
            holdsContent = true
            height = Self.expandedHeight
            return
        }
        let shouldAnimate = animated && MotionSettings.enabled && !reduceMotion
        if shouldAnimate {
            withAnimation(.easeInOut(duration: 0.22)) {
                height = 0
            }
        } else {
            height = 0
            holdsContent = false
        }
    }
}

extension View {
    /// Puts `BannerSlot` under this screen. A VStack rather than `safeAreaInset`: an inset
    /// applied outside a NavigationStack does not reach pushed screens or the sheet's own
    /// bottom inset, so the banner covered 入今局 / 開波 (seen in UI test screenshots).
    /// The VStack gives the content only the space above the banner, so every bottom
    /// button sits above it; the slot keeps the banner's full height while ads are on.
    func bannerSlot(_ kind: BannerSlotKind = .shared) -> some View {
        modifier(BannerSlotModifier(kind: kind))
    }
}

private struct BannerSlotModifier: ViewModifier {
    var kind: BannerSlotKind = .shared
    @Environment(\.appTheme) private var theme

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
            BannerSlot(kind: kind)
        }
        .background(Color(theme.background).ignoresSafeArea())
    }
}

struct AdSafeGap: View {
    var body: some View {
        Color.clear
            .frame(height: 18)
            .accessibilityLabel("安全距離")
    }
}
