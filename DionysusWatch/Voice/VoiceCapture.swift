import Foundation
import AVFoundation
import WatchConnectivity

/// Listens on the watch and streams the voice to the phone, which sends the words back as they are said.
/// It stops by itself on a pause after speech, and gives the orb a level to move with.
@MainActor @Observable
final class VoiceCapture {
    static let shared = VoiceCapture()

    enum Phase: Equatable { case idle, listening, finishing }
    private(set) var phase: Phase = .idle
    /// Loudness, 0 to 1, smoothed: the orb's edge follows it.
    private(set) var level: Double = 0
    /// The words so far.
    private(set) var text = ""
    /// The phone is there to do the listening.
    private(set) var phoneReady = false

    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private let out = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private var id = ""
    private var pending = Data()
    private var lastVoice = Date()
    private var started = Date()
    private var heardSomething = false
    private var finalText: String?
    private var onDone: ((String) -> Void)?

    init() {
        refresh()
        NotificationCenter.default.addObserver(forName: .phoneReachability, object: nil, queue: .main) { _ in
            Task { @MainActor in VoiceCapture.shared.refresh() }
        }
        KeySync.shared.onVoice = { message, _ in
            Task { @MainActor in VoiceCapture.shared.receive(message) }
        }
    }

    func refresh() {
        let s = WCSession.default
        phoneReady = WCSession.isSupported() && s.activationState == .activated && s.isReachable
    }

    /// Starts listening. `done` gets the words once the speaker pauses (empty when nothing was heard).
    func start(done: @escaping (String) -> Void) {
        guard phase == .idle else { return }
        refresh()
        guard phoneReady else { done(""); return }
        onDone = done
        id = UUID().uuidString
        text = ""; finalText = nil; heardSomething = false; pending = Data()
        started = Date(); lastVoice = Date()
        phase = .listening
        WCSession.default.sendMessage(["voice": "start", "id": id], replyHandler: { reply in
            if reply["ok"] as? Bool != true { Task { @MainActor in VoiceCapture.shared.cancel() } }
        }, errorHandler: { _ in Task { @MainActor in VoiceCapture.shared.cancel() } })
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement)
            try session.setActive(true)
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let inFormat = input.outputFormat(forBus: 0)
            converter = AVAudioConverter(from: inFormat, to: out)
            input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { buffer, _ in
                let rms = Self.rms(buffer)
                let pcm = Self.convert(buffer, with: VoiceCapture.convRef, to: VoiceCapture.outRef)
                Task { @MainActor in VoiceCapture.shared.take(rms: rms, pcm: pcm) }
            }
            VoiceCapture.convRef = converter
            try engine.start()
            self.engine = engine
        } catch {
            cancel()
        }
    }

    /// Tap again: stop now and use what was heard.
    func stop() {
        guard phase == .listening else { return }
        phase = .finishing
        teardown()
        flush()
        WCSession.default.sendMessage(["voice": "stop", "id": id], replyHandler: nil, errorHandler: nil)
        // the phone sends the final words; if it is slow, the last partial ones do
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            if phase == .finishing { complete(finalText ?? text) }
        }
    }

    func cancel() {
        teardown()
        let done = onDone
        reset()
        done?("")
    }

    // MARK: -

    nonisolated(unsafe) static var convRef: AVAudioConverter?
    nonisolated static var outRef: AVAudioFormat { AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)! }

    private func take(rms: Float, pcm: Data?) {
        guard phase == .listening else { return }
        // a quiet room sits near 0.005; speech is ten times that
        let norm = min(1, max(0, Double((log10(max(rms, 1e-5)) + 3.2) / 2.2)))
        level = level * 0.6 + norm * 0.4
        if norm > 0.42 { lastVoice = Date(); heardSomething = true }
        if let pcm { pending.append(pcm) }
        if pending.count >= 6400 { flush() }   // about 0.2 s
        let quiet = Date().timeIntervalSince(lastVoice)
        let total = Date().timeIntervalSince(started)
        if (heardSomething && !text.isEmpty && quiet > 1.3) || total > 12 || (!heardSomething && total > 6) { stop() }
    }

    private func flush() {
        guard !pending.isEmpty else { return }
        let chunk = pending; pending = Data()
        WCSession.default.sendMessage(["voice": "audio", "id": id, "pcm": chunk], replyHandler: nil, errorHandler: nil)
    }

    private func receive(_ m: [String: Any]) {
        guard m["id"] as? String == id, let words = m["text"] as? String else { return }
        switch m["voice"] as? String {
        case "partial": if !words.isEmpty { text = words; lastVoice = max(lastVoice, Date().addingTimeInterval(-0.4)) }
        case "final":
            finalText = words.isEmpty ? text : words
            text = finalText ?? text
            if phase == .finishing { complete(text) }
        default: break
        }
    }

    private func complete(_ words: String) {
        let done = onDone
        reset()
        done?(words)
    }

    private func reset() {
        phase = .idle; level = 0; onDone = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func teardown() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    nonisolated private static func rms(_ b: AVAudioPCMBuffer) -> Float {
        guard let ch = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += ch[i] * ch[i] }
        return (sum / Float(b.frameLength)).squareRoot()
    }

    nonisolated private static func convert(_ b: AVAudioPCMBuffer, with conv: AVAudioConverter?, to fmt: AVAudioFormat) -> Data? {
        guard let conv else { return nil }
        let ratio = fmt.sampleRate / b.format.sampleRate
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * ratio) + 32) else { return nil }
        var fed = false
        var err: NSError?
        conv.convert(to: outBuf, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return b
        }
        guard err == nil, outBuf.frameLength > 0, let p = outBuf.int16ChannelData?[0] else { return nil }
        return Data(bytes: p, count: Int(outBuf.frameLength) * 2)
    }
}
