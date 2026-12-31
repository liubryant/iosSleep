import Foundation
import AVFoundation
import SwiftUI
import UIKit
import WebKit

#if canImport(BUAdSDK)
import BUAdSDK
#endif

@MainActor
final class PangleDrawFeedAdLoader: NSObject, ObservableObject {
    struct Presentation {
        let view: UIView
        let size: CGSize
        let isTemplate: Bool
    }

    @Published private(set) var presentation: Presentation?
    @Published var isHidden = false

    private let slotID: String
    private var didRequest = false
    private var requestedWidth: CGFloat = 0
    private let cardHeight: CGFloat = 164
    private var imageTask: URLSessionDataTask?

    #if canImport(BUAdSDK)
    private var nativeManager: BUNativeAdsManager?
    private var nativeAd: BUNativeAd?
    private var templateManager: BUNativeExpressAdManager?
    private var templateView: BUNativeExpressAdView?
    #endif

    init(slotID: String = AppConstants.drawFeedSlotID) {
        self.slotID = slotID
        super.init()
    }

    func loadIfNeeded(width: CGFloat) {
        guard !didRequest, !isHidden, width.isFinite, width > 0 else { return }
        guard ConsentStore.agreementAccepted, !AppConstants.isAdDisabled else {
            isHidden = true
            return
        }
        didRequest = true
        requestedWidth = width

        #if canImport(BUAdSDK)
        if PangleAdManager.shared.isSDKInitialized() {
            loadNative()
        } else {
            PangleAdManager.shared.initialize { [weak self] success in
                DispatchQueue.main.async {
                    guard let self, !self.isHidden else { return }
                    if success { self.loadNative() } else { self.isHidden = true }
                }
            }
        }
        #else
        isHidden = true
        #endif
    }

    /// Check the SDK's readiness immediately before using an unshown prefetched ad.
    var canPresentPrefetchedAd: Bool {
        guard presentation != nil else { return true }
        #if canImport(BUAdSDK)
        if let nativeAd { return nativeAd.mediation?.isReady == true }
        if let templateView { return templateView.isReady }
        #endif
        return false
    }

    func prepareForDisplay() {
        #if canImport(BUAdSDK)
        nativeAd?.rootViewController = PangleAdRootViewController.current()
        templateView?.rootViewController = PangleAdRootViewController.current()
        #endif
    }

    func invalidate() {
        isHidden = true
        imageTask?.cancel()
        imageTask = nil
        presentation?.view.removeFromSuperview()
        presentation = nil
        #if canImport(BUAdSDK)
        nativeAd?.unregisterView()
        nativeAd = nil
        let oldNativeManager = nativeManager
        let oldTemplateManager = templateManager
        nativeManager = nil
        templateManager = nil
        templateView = nil
        oldNativeManager?.mediation?.destory()
        oldTemplateManager?.mediation?.destory()
        #endif
    }
}

/// Owns a small, in-memory cache of independent SDK ads for the home feed.
/// A loaded creative stays tied to its placement index; no UIView is shared between rows.
@MainActor
final class PangleDrawFeedAdCache: ObservableObject {
    private struct Entry {
        let loader: PangleDrawFeedAdLoader
        let width: CGFloat
        let createdAt: Date
        var lastUsed: Date
        var hasBeenClaimed = false
    }

    private let capacity = 6
    private let prefetchCount = 2
    private let cacheLifetime: TimeInterval = 120
    private let failureBackoff: TimeInterval = 30
    private var entries: [Int: Entry] = [:]
    private var visibleSlots: Set<Int> = []
    private var width: CGFloat = 0
    private var slotCount = 0

    func updateLayout(width: CGFloat, slotCount: Int) {
        guard width.isFinite, width > 0 else { return }
        self.width = width
        self.slotCount = slotCount
        let obsolete = entries.keys.filter { $0 > slotCount && !visibleSlots.contains($0) }
        obsolete.forEach(remove)
        prefetch(startingAt: 1)
    }

    func prefetch(startingAt index: Int) {
        guard width > 0, index <= slotCount,
              ConsentStore.agreementAccepted, !AppConstants.isAdDisabled else { return }
        let last = min(slotCount, index + prefetchCount - 1)
        for slot in max(1, index)...last {
            if visibleSlots.contains(slot) { continue }
            _ = entry(for: slot, width: width, claiming: false)
        }
    }

    func acquire(slot: Int, width: CGFloat) -> PangleDrawFeedAdLoader {
        visibleSlots.insert(slot)
        let loader = entry(for: slot, width: max(width, 150), claiming: true)
        loader.prepareForDisplay()
        prefetch(startingAt: slot + 1)
        return loader
    }

    func release(slot: Int) {
        visibleSlots.remove(slot)
        if slot > slotCount { remove(slot) }
        trimCache()
    }

    private func entry(for slot: Int, width: CGFloat, claiming: Bool) -> PangleDrawFeedAdLoader {
        let now = Date()
        if var existing = entries[slot] {
            let age = now.timeIntervalSince(existing.createdAt)
            let expired = age >= (existing.loader.isHidden ? failureBackoff : cacheLifetime)
            let resized = abs(existing.width - width) > 50
            let invalid = claiming && !existing.hasBeenClaimed && !existing.loader.canPresentPrefetchedAd
            if !expired && !resized && !invalid {
                existing.lastUsed = now
                if claiming { existing.hasBeenClaimed = true }
                entries[slot] = existing
                return existing.loader
            }
            remove(slot)
        }

        let loader = PangleDrawFeedAdLoader()
        entries[slot] = Entry(loader: loader, width: width, createdAt: now, lastUsed: now, hasBeenClaimed: claiming)
        trimCache(protecting: slot)
        loader.loadIfNeeded(width: width)
        return loader
    }

    private func trimCache(protecting slot: Int? = nil) {
        while entries.count > capacity {
            let oldest = entries.keys.filter { !visibleSlots.contains($0) && $0 != slot }
                .min { entries[$0]!.lastUsed < entries[$1]!.lastUsed }
            guard let oldest else { return }
            remove(oldest)
        }
    }

    private func remove(_ slot: Int) {
        entries.removeValue(forKey: slot)?.loader.invalidate()
    }
}

#if canImport(BUAdSDK)
extension PangleDrawFeedAdLoader: @preconcurrency BUMNativeAdsManagerDelegate, @preconcurrency BUNativeExpressAdViewDelegate, BUCustomEventProtocol {
    private func makeSlot() -> BUAdSlot {
        let slot = BUAdSlot()
        slot.id = slotID
        slot.adType = .feed
        slot.position = .feed
        let imageSize = BUSize(by: .feed690_388)
        slot.imgSize = imageSize
        slot.imgSizeArray = [imageSize]
        slot.mediation.mutedIfCan = true
        slot.ext = [
            BUMAdLoadingParamNAIsMute: true,
            BUMAdLoadingParamIsClickable: true
        ]
        return slot
    }

    private func loadNative() {
        let slot = makeSlot()
        slot.adSize = CGSize(width: requestedWidth, height: cardHeight)
        let iconSize = BUSize()
        iconSize.width = 100
        iconSize.height = 100
        slot.iconSize = iconSize
        let manager = BUNativeAdsManager(slot: slot)
        manager.adSize = slot.adSize
        if let presenter = PangleAdRootViewController.current() {
            manager.mediation?.rootViewController = presenter
        }
        manager.delegate = self
        nativeManager = manager
        manager.loadAdData(withCount: 1)
    }

    private func hideAd(reason: String) {
        invalidate()
        print("csjad draw_feed_hidden slotID=\(slotID), reason=\(reason)")
    }

    private func loadTemplate(reason: String) {
        guard templateManager == nil, !isHidden else { return }
        imageTask?.cancel()
        imageTask = nil
        presentation = nil
        nativeAd?.unregisterView()
        nativeAd = nil
        let previousManager = nativeManager
        nativeManager = nil
        previousManager?.mediation?.destory()

        print("csjad draw_feed_template_fallback slotID=\(slotID), reason=\(reason)")
        let manager = BUNativeExpressAdManager(
            slot: makeSlot(), adSize: CGSize(width: requestedWidth, height: 0)
        )
        manager.delegate = self
        templateManager = manager
        manager.loadAdData(withCount: 1)
    }

    func nativeAdsManagerSuccess(toLoad adsManager: BUNativeAdsManager, nativeAds: [BUNativeAd]?) {
        guard nativeManager === adsManager else { return }
        guard let ad = nativeAds?.first, let mediation = ad.mediation,
              !mediation.isExpressAd, mediation.isReady else {
            loadTemplate(reason: "No ready self-rendered creative")
            return
        }

        let canvas = mediation.canvasView
        guard canvas.hasSupportActionBtn, configure(canvas) else {
            loadTemplate(reason: "Creative does not provide display media and a configurable CTA")
            return
        }
        nativeAd = ad
        ad.rootViewController = PangleAdRootViewController.current()
        ad.registerContainer(canvas, withClickableViews: [canvas.callToActionBtn])
        canvas.registerClickableViews([canvas.callToActionBtn])
        // The ad is not usable until its image is decoded. Prefetch the asset as well.
        if canvas.mediaView == nil, canvas.imageView.image == nil,
           let url = canvas.data?.imageAry?.first?.imageURL.flatMap({ URL(string: $0) }) {
            imageTask = URLSession.shared.dataTask(with: url) { [weak self, weak ad, weak canvas] bytes, _, _ in
                let image = bytes.flatMap { UIImage(data: $0) }
                DispatchQueue.main.async {
                    guard let self, let ad, let canvas, self.nativeAd === ad, !self.isHidden else { return }
                    self.imageTask = nil
                    guard let image else {
                        self.loadTemplate(reason: "Creative image could not be loaded")
                        return
                    }
                    canvas.imageView.image = image
                    self.presentNativeCanvas(canvas)
                }
            }
            imageTask?.resume()
        } else {
            presentNativeCanvas(canvas)
        }
    }

    private func presentNativeCanvas(_ canvas: BUMCanvasView) {
        presentation = Presentation(
            view: canvas,
            size: CGSize(width: requestedWidth, height: cardHeight),
            isTemplate: false
        )
    }

    func nativeAdsManager(_ adsManager: BUNativeAdsManager, didFailWithError error: Error?) {
        guard nativeManager === adsManager else { return }
        loadTemplate(reason: error?.localizedDescription ?? "Native ad load failed")
    }

    private func configure(_ canvas: BUMCanvasView) -> Bool {
        guard let data = canvas.data else { return false }
        let video = canvas.mediaView
        let imageURL = data.imageAry?.first?.imageURL.flatMap { URL(string: $0) }
        guard video != nil || imageURL != nil || canvas.imageView.image != nil else { return false }

        canvas.backgroundColor = UIColor(white: 0.10, alpha: 1)
        let mediaArea = UIView()
        mediaArea.backgroundColor = .black
        let media = video ?? canvas.imageView
        canvas.imageView.contentMode = .scaleAspectFit
        media.contentMode = .scaleAspectFit
        media.clipsToBounds = true
        muteAdMedia(in: media)

        let title = canvas.titleLabel
        title.text = data.adTitle
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.textColor = .white
        title.numberOfLines = 2

        let detail = canvas.descLabel
        detail.text = data.adDescription
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = UIColor(white: 0.70, alpha: 1)
        detail.numberOfLines = 2

        let button = canvas.callToActionBtn
        button.setTitle("查看详情", for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        button.backgroundColor = UIColor(white: 0.18, alpha: 1)
        button.layer.cornerRadius = 8

        let details = UIStackView(arrangedSubviews: [title, detail, button])
        details.axis = .vertical
        details.spacing = 8
        details.setCustomSpacing(12, after: detail)
        [mediaArea, details].forEach {
            canvas.addSubview($0)
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        mediaArea.addSubview(media)
        media.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            mediaArea.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            mediaArea.topAnchor.constraint(equalTo: canvas.topAnchor),
            mediaArea.bottomAnchor.constraint(equalTo: canvas.bottomAnchor),
            mediaArea.widthAnchor.constraint(equalTo: canvas.widthAnchor, multiplier: 0.56),
            details.leadingAnchor.constraint(equalTo: mediaArea.trailingAnchor, constant: 12),
            details.trailingAnchor.constraint(equalTo: canvas.trailingAnchor, constant: -12),
            details.centerYAnchor.constraint(equalTo: canvas.centerYAnchor),
            details.topAnchor.constraint(greaterThanOrEqualTo: canvas.topAnchor, constant: 8),
            details.bottomAnchor.constraint(lessThanOrEqualTo: canvas.bottomAnchor, constant: -8),
            button.heightAnchor.constraint(equalToConstant: 44)
        ])

        if video != nil {
            // Give the SDK video the creative's aspect ratio so its player does not crop.
            let width = data.videoResolutionWidth
            let height = data.videoResolutionHeight
            let isPortrait = data.imageMode.rawValue == 15 || data.imageMode.rawValue == 2002
            let ratio = width > 0 && height > 0 ? CGFloat(width) / CGFloat(height) : (isPortrait ? 9.0 / 16.0 : 16.0 / 9.0)
            let fillWidth = media.widthAnchor.constraint(equalTo: mediaArea.widthAnchor)
            fillWidth.priority = .defaultHigh
            NSLayoutConstraint.activate([
                media.centerXAnchor.constraint(equalTo: mediaArea.centerXAnchor),
                media.centerYAnchor.constraint(equalTo: mediaArea.centerYAnchor),
                media.widthAnchor.constraint(lessThanOrEqualTo: mediaArea.widthAnchor),
                media.heightAnchor.constraint(lessThanOrEqualTo: mediaArea.heightAnchor),
                media.widthAnchor.constraint(equalTo: media.heightAnchor, multiplier: ratio),
                fillWidth
            ])
        } else {
            NSLayoutConstraint.activate([
                media.leadingAnchor.constraint(equalTo: mediaArea.leadingAnchor),
                media.trailingAnchor.constraint(equalTo: mediaArea.trailingAnchor),
                media.topAnchor.constraint(equalTo: mediaArea.topAnchor),
                media.bottomAnchor.constraint(equalTo: mediaArea.bottomAnchor)
            ])
        }
        return true
    }

    func nativeExpressAdSuccess(toLoad manager: BUNativeExpressAdManager, views: [BUNativeExpressAdView]) {
        guard templateManager === manager, !isHidden else { return }
        guard let view = views.first else {
            hideAd(reason: "Template response was empty")
            return
        }
        templateView = view
        view.rootViewController = PangleAdRootViewController.current()
        view.render()
    }

    func nativeExpressAdFail(toLoad manager: BUNativeExpressAdManager, error: Error?) {
        guard templateManager === manager else { return }
        hideAd(reason: error?.localizedDescription ?? "Template ad load failed")
    }

    func nativeExpressAdViewRenderSuccess(_ view: BUNativeExpressAdView) {
        guard templateView === view, !isHidden else { return }
        let size = view.bounds.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            hideAd(reason: "Template rendered without a usable size")
            return
        }
        muteAdMedia(in: view)
        presentation = Presentation(view: view, size: size, isTemplate: true)
        print("csjad draw_feed_template_render_success slotID=\(slotID)")
    }

    func nativeExpressAdViewRenderFail(_ view: BUNativeExpressAdView, error: Error?) {
        guard templateView === view else { return }
        hideAd(reason: error?.localizedDescription ?? "Template ad render failed")
    }

    func nativeExpressAdView(_ view: BUNativeExpressAdView, dislikeWithReason filterWords: [BUDislikeWords]) {
        guard templateView === view else { return }
        hideAd(reason: "Template ad dismissed")
    }

    private func muteAdMedia(in view: UIView) {
        if let mediaView = view as? BUMediaAdView {
            // 信息流视频区域应响应广告点击，不作为播放/暂停控制器。
            mediaView.drawVideoClickEnable = false
        }
        muteLayers(in: view.layer)
        muteWebVideo(in: view)
        view.subviews.forEach { muteAdMedia(in: $0) }
    }

    private func muteLayers(in layer: CALayer) {
        if let playerLayer = layer as? AVPlayerLayer {
            playerLayer.player?.isMuted = true
            playerLayer.player?.volume = 0
        }
        layer.sublayers?.forEach { muteLayers(in: $0) }
    }

    private func muteWebVideo(in view: UIView) {
        guard let webView = view as? WKWebView else { return }
        let script = """
        document.querySelectorAll('video,audio').forEach(function(media) {
            media.muted = true;
            media.volume = 0;
        });
        """
        webView.evaluateJavaScript(script)
    }
}
#endif
