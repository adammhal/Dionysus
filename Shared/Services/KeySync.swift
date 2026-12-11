#if os(iOS) || os(watchOS)
import Foundation
import WatchConnectivity

/// Sends the TMDB and Real-Debrid keys set on the phone to the watch, so both use the same account.
final class KeySync: NSObject, WCSessionDelegate {
    static let shared = KeySync()

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Phone only: publish the current keys. Called on activation and whenever a key changes.
    func push() {
        #if os(iOS)
        let s = WCSession.default
        guard WCSession.isSupported(), s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return }
        try? s.updateApplicationContext([
            "tmdb": SettingsManager.shared.tmdbApiKey,
            "rd": SettingsManager.shared.realDebridApiKey,
        ])
        #endif
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        #if os(iOS)
        DispatchQueue.main.async { self.push() }
        #else
        apply(session.receivedApplicationContext)
        #endif
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) { apply(context) }

    /// Voice messages between the watch and the phone ("voice": start, audio, stop, partial, final).
    /// Each app sets this to its own handler; the reply, when there is one, says whether the phone can listen.
    var onVoice: (([String: Any], (([String: Any]) -> Void)?) -> Void)?

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard message["voice"] != nil else { return }
        onVoice?(message, nil)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message["voice"] != nil, let onVoice else { replyHandler(["ok": false]); return }
        onVoice(message, replyHandler)
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        NotificationCenter.default.post(name: .phoneReachability, object: nil)
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func sessionWatchStateDidChange(_ session: WCSession) { DispatchQueue.main.async { self.push() } }
    #endif

    private func apply(_ context: [String: Any]) {
        #if os(watchOS)
        DispatchQueue.main.async {
            let m = SettingsManager.shared
            if let rd = context["rd"] as? String, !rd.isEmpty, rd != m.realDebridApiKey { m.realDebridApiKey = rd }
            if let tmdb = context["tmdb"] as? String, !tmdb.isEmpty, tmdb != m.tmdbApiKey { m.tmdbApiKey = tmdb }
        }
        #endif
    }
}
extension Notification.Name {
    static let phoneReachability = Notification.Name("dionysus.phoneReachability")
}
#endif
