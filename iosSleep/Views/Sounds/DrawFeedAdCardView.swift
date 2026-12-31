import SwiftUI
import UIKit

struct DrawFeedAdCardView: View {
    let slot: Int
    let cache: PangleDrawFeedAdCache
    @State private var loader: PangleDrawFeedAdLoader?

    var body: some View {
        VStack(spacing: 0) {
            if let loader {
                DrawFeedAdContent(loader: loader)
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(.secondarySystemBackground))
                    .aspectRatio(2.2, contentMode: .fit)
            }
        }
        .background {
            GeometryReader { geometry in
                Color.clear.onAppear {
                    if loader == nil {
                        loader = cache.acquire(slot: slot, width: geometry.size.width)
                    }
                }
            }
        }
        .onDisappear {
            cache.release(slot: slot)
            loader = nil
        }
    }
}

private struct DrawFeedAdContent: View {
    @ObservedObject var loader: PangleDrawFeedAdLoader

    var body: some View {
        Group {
            if loader.isHidden {
                EmptyView()
            } else {
                GeometryReader { _ in
                    Group {
                        if let presentation = loader.presentation {
                            NativeAdRepresentable(presentation: presentation)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(alignment: .topLeading) {
                                    Text(SleepL10n.text("广告"))
                                        .font(.caption2)
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(.black.opacity(0.65))
                                        .clipShape(RoundedRectangle(cornerRadius: 4))
                                        .padding(8)
                                        .allowsHitTesting(false)
                                }
                        } else {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color(.secondarySystemBackground))
                                .overlay {
                                    ProgressView()
                                }
                        }
                    }
                }
                .aspectRatio(adAspectRatio, contentMode: .fit)
            }
        }
    }

    private var adAspectRatio: CGFloat {
        guard let size = loader.presentation?.size else { return 2.2 }
        return size.width / size.height
    }
}

private struct NativeAdRepresentable: UIViewRepresentable {
    let presentation: PangleDrawFeedAdLoader.Presentation

    func makeUIView(context: Context) -> AdContainerView {
        AdContainerView()
    }

    func updateUIView(_ uiView: AdContainerView, context: Context) {
        uiView.show(presentation)
    }

    static func dismantleUIView(_ uiView: AdContainerView, coordinator: ()) {
        uiView.detach()
    }
}

private final class AdContainerView: UIView {
    private var presentation: PangleDrawFeedAdLoader.Presentation?

    func show(_ presentation: PangleDrawFeedAdLoader.Presentation) {
        guard self.presentation?.view !== presentation.view else { return }
        detach()
        self.presentation = presentation
        clipsToBounds = true
        addSubview(presentation.view)
        setNeedsLayout()
    }

    func detach() {
        if let view = presentation?.view, view.superview === self {
            view.removeFromSuperview()
        }
        presentation = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let presentation, bounds.width > 0, bounds.height > 0 else { return }
        let adView = presentation.view
        if presentation.isTemplate {
            let size = presentation.size
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            adView.bounds.size = size
            adView.center = CGPoint(x: bounds.midX, y: bounds.midY)
            adView.transform = CGAffineTransform(scaleX: scale, y: scale)
        } else {
            adView.frame = bounds
        }
    }
}
