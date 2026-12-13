import AVKit
import AetherEngine

/// Picture in Picture on tvOS (the engine's native path hands out its AVPlayerLayer for this). While the window
/// is up, the keeper holds the playback session so the player screen can close and the app stays usable; Restore
/// reopens the screen on the same session, and closing the window ends playback.
@MainActor
final class PiPKeeper: NSObject, AVPictureInPictureControllerDelegate {
    static let shared = PiPKeeper()
    private(set) var session: PlaySession?
    private var controller: AVPictureInPictureController?
    private var restoring = false
    /// Reopens the player screen (set by the root view).
    var reopen: ((PlayRequest) -> Void)?
    /// Closes the player screen without ending playback.
    var closeScreen: (() -> Void)?

    static func possible(_ engine: AetherEngine) -> Bool {
        AVPictureInPictureController.isPictureInPictureSupported() && engine.nativePlayerLayer != nil
    }

    /// tvOS shows the window only for the native path's AVPlayerLayer (the engine: AVKit "does not present
    /// sample-buffer content" on tvOS), so a software-decoded file has no window and no key.
    func start(_ s: PlaySession) {
        guard let layer = s.engine.nativePlayerLayer else { log("pip: no native layer (software path)"); return }
        let c = (controller?.playerLayer === layer ? controller : nil) ?? AVPictureInPictureController(playerLayer: layer)
        guard let c else { log("pip: controller refused the layer"); return }
        c.delegate = self
        controller = c
        session = s
        // the engine declares a long-form audio session on tvOS, which pins "possible" to false for a host-built
        // controller (engine docs, #116). Re-declare it plainly for the window; the HDMI link is already negotiated.
        do { try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .default) }
        catch { log("pip: audio session refused: \(error.localizedDescription)") }
        // a new controller is not "possible" for a moment; startPictureInPicture before that does nothing at all
        Task { @MainActor in
            for _ in 0..<40 where !c.isPictureInPicturePossible { try? await Task.sleep(for: .milliseconds(50)) }
            log("pip: possible \(c.isPictureInPicturePossible), starting")
            c.startPictureInPicture()
        }
    }
    /// Made ahead, once the picture is up, so the key starts the window at once.
    func prepare(_ s: PlaySession) {
        guard controller == nil, let layer = s.engine.nativePlayerLayer else { return }
        controller = AVPictureInPictureController(playerLayer: layer)
        controller?.delegate = self
    }

    /// The session for a screen opening on this request, if the window holds it.
    func take(_ r: PlayRequest) -> PlaySession? {
        guard let s = session, s.request.id == r.id else { return nil }
        return s
    }
    func holds(_ s: PlaySession) -> Bool { session === s && controller?.isPictureInPictureActive == true }

    func stop() { controller?.stopPictureInPicture() }

    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ c: AVPictureInPictureController) {
        MainActor.assumeIsolated { session?.engine.pictureInPictureActive = true }
    }
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ c: AVPictureInPictureController) {
        MainActor.assumeIsolated { closeScreen?() }
    }
    nonisolated func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        MainActor.assumeIsolated {
            log("pip: failed to start: \(error.localizedDescription)"); session?.engine.pictureInPictureActive = false; session = nil; controller = nil }
    }
    nonisolated func pictureInPictureController(_ c: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated {
            restoring = true
            if let r = session?.request { reopen?(r) }
        }
        done(true)
    }
    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            session?.engine.pictureInPictureActive = false
            // closed from the window, not restored: playback ends
            if !restoring { session?.stop() }
            restoring = false
            controller = nil
            // the reopened screen has the session now
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.session = nil }
        }
    }
}
