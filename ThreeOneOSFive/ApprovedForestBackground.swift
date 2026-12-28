import SwiftUI
import AVFoundation
import UIKit

/// Decorative, local animated background. It never intercepts touches.
/// Add the bundled movie and existing ForestBackdrop asset to your app target.
@MainActor
public struct ApprovedForestBackground: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let isVisible: Bool

    public init(isVisible: Bool = true) {
        self.isVisible = isVisible
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                Image("ForestBackdrop")
                    .resizable()
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()

                if !reduceMotion, isVisible,
                   let url = Bundle.main.url(forResource: "Floresta_Fluxo_Continuo",
                                             withExtension: "mp4") {
                    ForestMovieSurface(
                        url: url,
                        shouldPlay: scenePhase == .active
                    )
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

@MainActor
private final class ForestPlayerSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

@MainActor
private struct ForestMovieSurface: UIViewRepresentable {
    let url: URL
    let shouldPlay: Bool

    @MainActor
    final class Coordinator {
        // Keep the looper alive for the entire visible lifetime of the view.
        let player = AVQueuePlayer()
        private var looper: AVPlayerLooper?

        init(url: URL) {
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            looper = AVPlayerLooper(player: player,
                                   templateItem: AVPlayerItem(url: url))
        }

        func setPlaying(_ playing: Bool) {
            if playing {
                if player.rate == 0 { player.play() }
            } else {
                player.pause()
            }
        }

        func stop() {
            player.pause()
            looper?.disableLooping()
            looper = nil
            player.removeAllItems()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIView(context: Context) -> ForestPlayerSurface {
        let view = ForestPlayerSurface()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.videoLayer.videoGravity = .resizeAspectFill
        view.videoLayer.player = context.coordinator.player
        context.coordinator.setPlaying(shouldPlay)
        return view
    }

    func updateUIView(_ uiView: ForestPlayerSurface, context: Context) {
        context.coordinator.setPlaying(shouldPlay)
    }

    static func dismantleUIView(_ uiView: ForestPlayerSurface,
                                coordinator: Coordinator) {
        coordinator.stop()
        uiView.videoLayer.player = nil
    }
}
