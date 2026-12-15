import Foundation
import SwiftUI
import UIKit

// 실제 광고 ID는 출시 앱에서만 사용합니다. Lite와 개발 구성은 Google 샘플 ID로 격리합니다.
enum FrameAdMode: String {
    case test, live
}

enum FrameAdConfiguration {
    static let releaseBundle = "com.wonjongseo.frame"
    static let testAppID = "ca-app-pub-3940256099942544~1458002511"
    static let liveAppID = "ca-app-pub-9712392194582442~4405398726"

    static func resolve(mode: String?, bundleID: String?, appID: String?) -> FrameAdMode? {
        if mode == "test", appID == testAppID { return .test }
        if mode == "live", bundleID == releaseBundle, appID == liveAppID { return .live }
        return nil
    }

    static var mode: FrameAdMode? {
        #if targetEnvironment(macCatalyst)
        return nil
        #else
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              ProcessInfo.processInfo.environment["FRAME_DISABLE_ADS"] != "1" else { return nil }
        return resolve(mode: Bundle.main.object(forInfoDictionaryKey: "FrameAdMode") as? String,
                       bundleID: Bundle.main.bundleIdentifier,
                       appID: Bundle.main.object(forInfoDictionaryKey: "GADApplicationIdentifier") as? String)
        #endif
    }

    static func unit(_ type: Placement, mode: FrameAdMode) -> String {
        switch (type, mode) {
        case (.banner, .test): return "ca-app-pub-3940256099942544/2934735716"
        case (.adaptiveBanner, .test): return "ca-app-pub-3940256099942544/2435281174"
        case (.native, .test): return "ca-app-pub-3940256099942544/3986624511"
        case (.interstitial, .test): return "ca-app-pub-3940256099942544/4411468910"
        case (.banner, .live), (.adaptiveBanner, .live): return "ca-app-pub-9712392194582442/4854001613"
        case (.native, .live): return "ca-app-pub-9712392194582442/6513346451"
        case (.interstitial, .live): return "ca-app-pub-9712392194582442/9723184914"
        }
    }

    enum Placement { case banner, adaptiveBanner, native, interstitial }
}

// 저장/공유가 실제 성공한 하나의 결과를 한 번만 소비합니다. 시도·실패·취소는 재노출하지 않습니다.
struct FrameExportAdGate {
    private(set) var resultID: UUID?
    private(set) var delivered = false
    private(set) var consumed = false

    mutating func rendered() { resultID = UUID(); delivered = false; consumed = false }
    mutating func recordDelivery(result id: UUID?) {
        guard let id, id == resultID else { return }
        delivered = true
    }
    mutating func consume() -> Bool {
        guard resultID != nil, delivered, !consumed else { return false }
        consumed = true
        return true
    }
    mutating func reset() { self = FrameExportAdGate() }
}

// 방향과 재생 여부에 관계없이 일반 편집의 독립된 광고 영역을 예약합니다.
enum FrameAdLayoutPolicy {
    static let standardBannerSize = CGSize(width: 320, height: 50)
    static let bannerSpacing: CGFloat = 20
    // 상단 바·재생 제어·도구 한 행과 타임라인이 최소한 남도록 보호합니다.
    static let minimumEditorHeight: CGFloat = 230

    static func bannerFits(_ banner: CGSize, in size: CGSize) -> Bool {
        banner.width.isFinite && banner.height.isFinite && size.width.isFinite && size.height.isFinite &&
            banner.width > 0 && banner.height > 0 && banner.width <= size.width &&
            size.height - banner.height - bannerSpacing >= minimumEditorHeight
    }

    static func bannerAllowed(size: CGSize) -> Bool {
        bannerFits(standardBannerSize, in: size)
    }

    // iPhone 가로 및 낮은 분할 창은 320×50, 충분한 높이의 큰 창은 적응형을 사용합니다.
    static func prefersAdaptive(size: CGSize) -> Bool {
        size.width >= 600 && size.height >= 560
    }

    static func homeInsertionIndex(count: Int) -> Int? {
        count > 0 ? min(4, count) : nil
    }
}

#if !targetEnvironment(macCatalyst)
import GoogleMobileAds
import UserMessagingPlatform

@MainActor
final class FrameAds: NSObject, ObservableObject, FullScreenContentDelegate {
    static let shared = FrameAds()
    @Published private(set) var ready = false
    @Published private(set) var privacyOptionsRequired = false
    private var starting = false
    private var sdkStarted = false
    private var loading = false
    private var prefetchGeneration = UUID()
    private var interstitial: InterstitialAd?
    private var loadedAt: Date?
    private var presenting = false
    private var afterPresentation: (() -> Void)?

    // 화면과 연결된 controller를 사용하여 다른 창이나 시스템 공유 시트 위에 광고를 올리지 않습니다.
    static func presenter(from anchor: UIViewController?) -> UIViewController? {
        guard let anchor, let window = anchor.viewIfLoaded?.window,
              window.windowScene?.activationState == .foregroundActive,
              var controller = window.rootViewController else { return nil }
        while let presented = controller.presentedViewController { controller = presented }
        guard !controller.isBeingDismissed, !controller.isBeingPresented,
              !(controller is UIActivityViewController), !(controller is UIAlertController),
              controller.viewIfLoaded?.window === window else { return nil }
        return controller
    }

    func activate(from anchor: UIViewController) {
        guard let mode = FrameAdConfiguration.mode, !ready, !starting else { return }
        starting = true
        // 샘플 App/광고 ID는 실제 수익 요청과 섞이지 않습니다.
        if mode == .test { startSDK(); return }
        ConsentInformation.shared.requestConsentInfoUpdate(with: RequestParameters()) { [weak self, weak anchor] error in
            Task { @MainActor in
                guard let self else { return }
                self.privacyOptionsRequired = ConsentInformation.shared.privacyOptionsRequirementStatus == .required
                if error != nil || anchor?.viewIfLoaded?.window == nil {
                    self.finishConsent()
                    return
                }
                // 홈 연결이 유효할 때에만 동의 화면을 표시합니다.
                guard let window = anchor?.viewIfLoaded?.window,
                      window.rootViewController?.presentedViewController == nil,
                      let controller = Self.presenter(from: anchor) else { self.finishConsent(); return }
                do { try await ConsentForm.loadAndPresentIfRequired(from: controller) }
                catch { /* 이전 유효 동의가 없으면 광고 없이 사용합니다. */ }
                self.finishConsent()
            }
        }
    }

    private func finishConsent() {
        privacyOptionsRequired = ConsentInformation.shared.privacyOptionsRequirementStatus == .required
        guard ConsentInformation.shared.canRequestAds else {
            starting = false
            ready = false
            clearPrefetch()
            return
        }
        startSDK()
    }

    private func startSDK() {
        if sdkStarted {
            starting = false; ready = true; prepareInterstitial()
            return
        }
        MobileAds.shared.start { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.sdkStarted = true; self.starting = false; self.ready = true
                self.prepareInterstitial()
            }
        }
    }

    func showPrivacyOptions(from anchor: UIViewController?) {
        guard FrameAdConfiguration.mode == .live, let presenter = Self.presenter(from: anchor) else { return }
        Task { @MainActor in
            do { try await ConsentForm.presentPrivacyOptionsForm(from: presenter) }
            catch { return }
            finishConsent()
        }
    }

    func clearPrefetch() { interstitial = nil; loadedAt = nil; prefetchGeneration = UUID() }

    func prepareInterstitial() {
        guard ready, !loading, !presenting, let mode = FrameAdConfiguration.mode else { return }
        if let loadedAt, interstitial != nil, Date().timeIntervalSince(loadedAt) < 55 * 60 { return }
        clearPrefetch()
        loading = true
        let generation = prefetchGeneration
        Task { @MainActor in
            defer { loading = false }
            guard ready else { return }
            let ad = try? await InterstitialAd.load(with: FrameAdConfiguration.unit(.interstitial, mode: mode), request: Request())
            guard ready, generation == prefetchGeneration else { return }
            interstitial = ad
            if ad != nil { loadedAt = Date() }
        }
    }

    // 광고가 준비되지 않았다면 즉시 돌아갑니다. 닫힌 화면에서 늦게 광고를 띄우지 않습니다.
    func presentInterstitial(from anchor: UIViewController?, completion: @escaping () -> Void) {
        guard ready, !presenting, let ad = interstitial, let loadedAt,
              Date().timeIntervalSince(loadedAt) < 55 * 60,
              let controller = Self.presenter(from: anchor) else {
            completion()
            return
        }
        do { try ad.canPresent(from: controller) }
        catch { clearPrefetch(); completion(); return }
        interstitial = nil; self.loadedAt = nil
        presenting = true
        afterPresentation = completion
        ad.fullScreenContentDelegate = self
        // 화면이 닫힐 때까지 SDK 객체를 강하게 소유합니다.
        presentingAd = ad
        ad.present(from: controller)
    }

    private var presentingAd: InterstitialAd?
    func adDidDismissFullScreenContent(_ ad: FullScreenPresentingAd) { finishPresentation() }
    func ad(_ ad: FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) { finishPresentation() }

    private func finishPresentation() {
        guard presenting else { return }
        presenting = false; presentingAd = nil
        let completion = afterPresentation; afterPresentation = nil
        completion?()
        // 다음 요청은 홈/다음 내보내기 진입에서 수행합니다.
    }
}

private final class FrameAdAnchorController: UIViewController {
    var available: ((UIViewController) -> Void)?
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        available?(self)
    }
}
#endif

// 테스트 호스트/Catalyst에서도 편집 기능은 광고 없이 동일하게 동작합니다.
@MainActor
struct FrameAdAnchor: UIViewControllerRepresentable {
    var available: (UIViewController) -> Void
    func makeUIViewController(context: Context) -> UIViewController {
        #if !targetEnvironment(macCatalyst)
        let controller = FrameAdAnchorController()
        controller.available = available
        controller.view.backgroundColor = .clear
        return controller
        #else
        return UIViewController()
        #endif
    }
    func updateUIViewController(_ controller: UIViewController, context: Context) {
        #if !targetEnvironment(macCatalyst)
        (controller as? FrameAdAnchorController)?.available = available
        #endif
    }
    static func dismantleUIViewController(_ controller: UIViewController, coordinator: ()) {
        #if !targetEnvironment(macCatalyst)
        (controller as? FrameAdAnchorController)?.available = nil
        #endif
    }
}

@MainActor
struct FrameAdHomeBootstrap: View {
    var body: some View {
        #if !targetEnvironment(macCatalyst)
        FrameAdAnchor { controller in
            FrameAds.shared.activate(from: controller)
            FrameAds.shared.prepareInterstitial()
        }.frame(width: 1, height: 1).allowsHitTesting(false).accessibilityHidden(true)
        #else
        EmptyView()
        #endif
    }
}

@MainActor
struct FrameAdPrivacySettings: View {
    @Environment(\.locale) private var frameDisplayLocale
    #if !targetEnvironment(macCatalyst)
    @ObservedObject private var ads = FrameAds.shared
    @State private var anchor: UIViewController?
    #endif
    var body: some View {
        let _ = frameDisplayLocale
        #if !targetEnvironment(macCatalyst)
        if FrameAdConfiguration.mode != nil {
            if ads.privacyOptionsRequired {
                Button(AppString.adPrivacySettings.localized) { ads.showPrivacyOptions(from: anchor) }
                    .background(FrameAdAnchor { anchor = $0 }.frame(width: 1, height: 1))
            }
            if let url = URL(string: "https://support.google.com/ads/troubleshooter/4578507") {
                Link(AppString.reportAnInappropriateAd.localized, destination: url)
            }
        }
        #else
        EmptyView()
        #endif
    }
}

@MainActor
struct FrameHomeNativeSlot: View {
    let suspended: Bool
    #if !targetEnvironment(macCatalyst)
    @ObservedObject private var ads = FrameAds.shared
    @State private var loaded = false
    #endif
    var body: some View {
        #if !targetEnvironment(macCatalyst)
        if ads.ready, let mode = FrameAdConfiguration.mode {
            FrameNativeAdSurface(mode: mode, suspended: suspended, loaded: $loaded)
                .frame(height: loaded ? 250 : 0)
                .clipped()
                .contentShape(Rectangle())
                .allowsHitTesting(loaded && !suspended)
                .accessibilityHidden(!loaded || suspended)
                .padding(.vertical, loaded ? 10 : 0)
        }
        #else
        EmptyView()
        #endif
    }
}

// 일반 편집의 GeometryReader 크기를 먼저 계산해 광고 갱신에서 타임라인 크기 변경을 차단합니다.
@MainActor
struct FrameEditorBannerLayout: View {
    let size: CGSize
    let enabled: Bool
    let suspended: Bool
    let content: (CGSize) -> AnyView
    #if !targetEnvironment(macCatalyst)
    @ObservedObject private var ads = FrameAds.shared

    private func bannerSize() -> (adaptive: Bool, adSize: AdSize) {
        if FrameAdLayoutPolicy.prefersAdaptive(size: size) {
            let candidate = currentOrientationAnchoredAdaptiveBanner(width: floor(size.width - 32))
            if FrameAdLayoutPolicy.bannerFits(candidate.size, in: size) { return (true, candidate) }
        }
        return (false, AdSizeBanner)
    }
    #endif

    var body: some View {
        #if !targetEnvironment(macCatalyst)
        // 동의/SDK 준비가 늦게 끝나도 처음부터 슬롯을 유지하고, 준비 후 같은 영역에서 요청합니다.
        if enabled, FrameAdLayoutPolicy.bannerAllowed(size: size), let mode = FrameAdConfiguration.mode {
            let selection = bannerSize()
            let adSize = selection.adSize
            let height = adSize.size.height
            let spacing = FrameAdLayoutPolicy.bannerSpacing
            let available = CGSize(width: size.width, height: size.height - height - spacing)
            let bannerSuspended = suspended || !ads.ready
            VStack(spacing: 0) {
                content(available).frame(height: available.height)
                Color.clear.frame(height: spacing).allowsHitTesting(false).accessibilityHidden(true)
                FrameBannerAdSurface(mode: mode, adaptive: selection.adaptive, adSize: adSize, suspended: bannerSuspended)
                    .id(selection.adaptive)
                    .frame(width: adSize.size.width, height: height)
                    .allowsHitTesting(!bannerSuspended)
                    .accessibilityHidden(bannerSuspended)
            }
        } else { content(size) }
        #else
        content(size)
        #endif
    }
}

#if !targetEnvironment(macCatalyst)
@MainActor
private struct FrameBannerAdSurface: UIViewControllerRepresentable {
    let mode: FrameAdMode
    let adaptive: Bool
    let adSize: AdSize
    let suspended: Bool

    func makeUIViewController(context: Context) -> BannerController {
        BannerController(mode: mode, adaptive: adaptive, adSize: adSize, suspended: suspended)
    }
    func updateUIViewController(_ controller: BannerController, context: Context) {
        controller.update(adSize: adSize, suspended: suspended)
    }
    final class BannerController: UIViewController {
        let mode: FrameAdMode
        let adaptive: Bool
        let banner: BannerView
        private var currentSize: CGSize
        private var requested = false
        private var suspended: Bool
        init(mode: FrameAdMode, adaptive: Bool, adSize: AdSize, suspended: Bool) {
            self.mode = mode; self.adaptive = adaptive; self.suspended = suspended
            banner = BannerView(adSize: adSize); currentSize = adSize.size
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { return nil }
        override func viewDidLoad() {
            super.viewDidLoad()
            banner.isHidden = suspended
            banner.adUnitID = FrameAdConfiguration.unit(adaptive ? .adaptiveBanner : .banner, mode: mode)
            banner.rootViewController = self
            banner.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(banner)
            NSLayoutConstraint.activate([banner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                                         banner.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            requestIfVisible()
        }
        func update(adSize: AdSize, suspended: Bool) {
            self.suspended = suspended
            if currentSize != adSize.size {
                currentSize = adSize.size; banner.adSize = adSize; requested = false
            }
            banner.isHidden = suspended || !FrameAds.shared.ready
            requestIfVisible()
        }
        private func requestIfVisible() {
            guard !requested, !banner.isHidden, viewIfLoaded?.window != nil, FrameAds.shared.ready else { return }
            requested = true
            banner.load(Request())
        }
    }
}

@MainActor
private struct FrameNativeAdSurface: UIViewControllerRepresentable {
    let mode: FrameAdMode
    let suspended: Bool
    @Binding var loaded: Bool
    func makeUIViewController(context: Context) -> NativeController {
        NativeController(mode: mode, suspended: suspended) { value in Task { @MainActor in loaded = value } }
    }
    func updateUIViewController(_ controller: NativeController, context: Context) {
        controller.updateLoaded = { value in Task { @MainActor in loaded = value } }
        controller.update(suspended: suspended)
    }
    final class NativeController: UIViewController, NativeAdLoaderDelegate {
        let mode: FrameAdMode
        var updateLoaded: (Bool) -> Void
        private var loader: AdLoader?
        private var adView: NativeAdView?
        private var requested = false
        private var suspended: Bool

        init(mode: FrameAdMode, suspended: Bool, loaded: @escaping (Bool) -> Void) {
            self.mode = mode; self.suspended = suspended; updateLoaded = loaded
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { return nil }
        override func viewDidLoad() {
            super.viewDidLoad()
            view.clipsToBounds = true
            view.isUserInteractionEnabled = false
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            requestIfVisible()
        }
        func update(suspended: Bool) {
            self.suspended = suspended
            adView?.isHidden = suspended
            viewIfLoaded?.isUserInteractionEnabled = !suspended && adView != nil
            requestIfVisible()
        }
        private func requestIfVisible() {
            guard !requested, !suspended, viewIfLoaded?.window != nil, FrameAds.shared.ready else { return }
            requested = true
            let video = VideoOptions(); video.shouldStartMuted = true
            let loader = AdLoader(adUnitID: FrameAdConfiguration.unit(.native, mode: mode),
                                  rootViewController: self, adTypes: [.native], options: [video])
            self.loader = loader; loader.delegate = self; loader.load(Request())
        }
        func adLoader(_ adLoader: AdLoader, didFailToReceiveAdWithError error: Error) { updateLoaded(false) }
        func adLoader(_ adLoader: AdLoader, didReceive nativeAd: NativeAd) {
            guard viewIfLoaded?.window != nil, FrameAds.shared.ready else { return }
            adView?.removeFromSuperview()
            let ad = NativeAdView()
            ad.backgroundColor = .secondarySystemBackground
            ad.layer.cornerRadius = 12; ad.clipsToBounds = true
            let attribution = UILabel()
            attribution.text = AppString.ad.localized
            attribution.font = .preferredFont(forTextStyle: .caption2)
            attribution.textColor = .secondaryLabel
            attribution.heightAnchor.constraint(greaterThanOrEqualToConstant: 16).isActive = true
            let headline = UILabel(); headline.text = nativeAd.headline
            headline.font = .preferredFont(forTextStyle: .headline); headline.numberOfLines = 1
            let body = UILabel(); body.text = nativeAd.body
            body.font = .preferredFont(forTextStyle: .caption1); body.numberOfLines = 1
            body.isHidden = nativeAd.body == nil
            let cta = UILabel(); cta.text = nativeAd.callToAction
            cta.font = .preferredFont(forTextStyle: .subheadline); cta.textColor = .systemBlue
            cta.isHidden = nativeAd.callToAction == nil
            let media = MediaView(); media.mediaContent = nativeAd.mediaContent
            media.translatesAutoresizingMaskIntoConstraints = false
            media.heightAnchor.constraint(equalToConstant: 120).isActive = true
            let icon = UIImageView(image: nativeAd.icon?.image)
            icon.contentMode = .scaleAspectFit; icon.isHidden = nativeAd.icon == nil
            icon.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 32), icon.heightAnchor.constraint(equalToConstant: 32)])
            let titleRow = UIStackView(arrangedSubviews: nativeAd.icon == nil ? [headline] : [icon, headline])
            titleRow.axis = .horizontal; titleRow.spacing = 6
            let stack = UIStackView(arrangedSubviews: [attribution, titleRow, body, media, cta])
            stack.axis = .vertical; stack.spacing = 4; stack.translatesAutoresizingMaskIntoConstraints = false
            ad.addSubview(stack)
            // AdChoices는 SDK가 표시하고 우측 상단 공간을 확보합니다.
            NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: ad.leadingAnchor, constant: 12),
                                         stack.trailingAnchor.constraint(equalTo: ad.trailingAnchor, constant: -28),
                                         stack.topAnchor.constraint(equalTo: ad.topAnchor, constant: 8),
                                         stack.bottomAnchor.constraint(lessThanOrEqualTo: ad.bottomAnchor, constant: -8)])
            ad.headlineView = headline; ad.bodyView = body; ad.mediaView = media; ad.callToActionView = cta; ad.iconView = nativeAd.icon == nil ? nil : icon
            ad.nativeAd = nativeAd
            ad.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(ad)
            NSLayoutConstraint.activate([ad.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                                         ad.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                                         ad.topAnchor.constraint(equalTo: view.topAnchor),
                                         ad.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
            ad.isHidden = suspended
            adView = ad
            view.isUserInteractionEnabled = !suspended
            updateLoaded(true)
        }
    }
}
#endif
