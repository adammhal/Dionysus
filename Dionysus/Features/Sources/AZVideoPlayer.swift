import SwiftUI
import UIKit
import AVKit

struct AZVideoPlayer: UIViewControllerRepresentable {
    typealias TransitionCompletion = (AVPlayerViewController, UIViewControllerTransitionCoordinator) -> Void

    let player: AVPlayer?
    let controller = AVPlayerViewController()
    let willBeginFullScreenPresentationWithAnimationCoordinator: TransitionCompletion?
    let willEndFullScreenPresentationWithAnimationCoordinator: TransitionCompletion?
    let showsPlaybackControls: Bool
    let entersFullScreenWhenPlaybackBegins: Bool
    let pausesWhenFullScreenPlaybackEnds: Bool

    init(player: AVPlayer?,
         willBeginFullScreenPresentationWithAnimationCoordinator: TransitionCompletion? = nil,
         willEndFullScreenPresentationWithAnimationCoordinator: TransitionCompletion? = nil,
         showsPlaybackControls: Bool = true,
         entersFullScreenWhenPlaybackBegins: Bool = false,
         pausesWhenFullScreenPlaybackEnds: Bool = false) {
        self.player = player
        self.willBeginFullScreenPresentationWithAnimationCoordinator = willBeginFullScreenPresentationWithAnimationCoordinator
        self.willEndFullScreenPresentationWithAnimationCoordinator = willEndFullScreenPresentationWithAnimationCoordinator
        self.showsPlaybackControls = showsPlaybackControls
        self.entersFullScreenWhenPlaybackBegins = entersFullScreenWhenPlaybackBegins
        self.pausesWhenFullScreenPlaybackEnds = pausesWhenFullScreenPlaybackEnds
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        controller.player = player
        controller.showsPlaybackControls = showsPlaybackControls
        controller.entersFullScreenWhenPlaybackBegins = entersFullScreenWhenPlaybackBegins
        controller.videoGravity = .resizeAspect
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        controller.player = player
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        var parent: AZVideoPlayer
        var timeControlStatusObservation: NSKeyValueObservation?
        var shouldEnterFullScreenOnNextPlay = true

        init(_ parent: AZVideoPlayer) {
            self.parent = parent
            super.init()
            timeControlStatusObservation = parent.player?.observe(\.timeControlStatus) { [weak self] player, _ in
                guard let self else { return }
                if player.timeControlStatus == .playing && self.shouldEnterFullScreenOnNextPlay
                    && self.parent.entersFullScreenWhenPlaybackBegins {
                    self.parent.controller.enterFullScreen(animated: true)
                } else if player.timeControlStatus == .playing {
                    self.shouldEnterFullScreenOnNextPlay = true
                }
            }
        }

        func playerViewController(_ playerViewController: AVPlayerViewController,
                                  willBeginFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
            parent.willBeginFullScreenPresentationWithAnimationCoordinator?(playerViewController, coordinator)
        }

        func playerViewController(_ playerViewController: AVPlayerViewController,
                                  willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
            if !parent.pausesWhenFullScreenPlaybackEnds {
                let isPlaying = parent.player?.timeControlStatus == .playing
                coordinator.animate(alongsideTransition: nil) { _ in
                    if isPlaying {
                        self.shouldEnterFullScreenOnNextPlay = false
                        self.parent.player?.play()
                    }
                }
            }
            parent.willEndFullScreenPresentationWithAnimationCoordinator?(playerViewController, coordinator)
        }
    }
}

extension AVPlayerViewController {
    func enterFullScreen(animated: Bool) {
        perform(NSSelectorFromString("enterFullScreenAnimated:completionHandler:"), with: animated, with: nil)
    }
}

