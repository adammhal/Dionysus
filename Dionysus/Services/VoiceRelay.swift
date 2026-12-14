import Foundation
import AVFoundation
import Speech
import WatchConnectivity

/// The watch has no speech recognition, so the phone does it: the watch streams 16 kHz mono audio,
/// this turns it into words as they are said and sends them straight back.
final class VoiceRelay {
    static let shared = VoiceRelay()

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var id: String?
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private let queue = DispatchQueue(label: "dionysus.voice")

    func start() {
        KeySync.shared.onVoice = { [weak self] message, reply in self?.queue.async { self?.handle(message, reply) } }
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined { SFSpeechRecognizer.requestAuthorization { _ in } }
    }

    private func handle(_ m: [String: Any], _ reply: (([String: Any]) -> Void)?) {
        switch m["voice"] as? String {
        case "start":
            guard SFSpeechRecognizer.authorizationStatus() == .authorized, let recognizer, recognizer.isAvailable else {
                reply?(["ok": false, "why": "speech"]); return
            }
            finish(cancel: true)
            let r = SFSpeechAudioBufferRecognitionRequest()
            r.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition { r.requiresOnDeviceRecognition = true }
            r.taskHint = .search
            r.contextualStrings = ["Dionysus", "season", "episode", "whole series", "Real-Debrid"]
            request = r
            let session = m["id"] as? String
            id = session
            task = recognizer.recognitionTask(with: r) { [weak self] result, error in
                guard let self, self.id == session else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    self.send(["voice": result.isFinal ? "final" : "partial", "id": session ?? "", "text": text])
                    if result.isFinal { self.queue.async { self.finish(cancel: false) } }
                } else if error != nil {
                    self.send(["voice": "final", "id": session ?? "", "text": ""])
                    self.queue.async { self.finish(cancel: false) }
                }
            }
            reply?(["ok": true])
        case "audio":
            guard m["id"] as? String == id, let data = m["pcm"] as? Data, let request else { reply?([:]); return }
            let frames = AVAudioFrameCount(data.count / 2)
            guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { reply?([:]); return }
            buffer.frameLength = frames
            data.withUnsafeBytes { raw in
                if let src = raw.baseAddress, let dst = buffer.int16ChannelData?[0] { memcpy(dst, src, Int(frames) * 2) }
            }
            request.append(buffer)
            reply?([:])
        case "stop":
            if m["id"] as? String == id { request?.endAudio() }
            reply?([:])
        default:
            reply?([:])
        }
    }

    private func finish(cancel: Bool) {
        if cancel { task?.cancel() }
        task = nil; request = nil
    }

    private func send(_ m: [String: Any]) {
        let s = WCSession.default
        guard s.activationState == .activated, s.isReachable else { return }
        s.sendMessage(m, replyHandler: nil, errorHandler: nil)
    }
}
