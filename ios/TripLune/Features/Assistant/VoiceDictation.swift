import AVFoundation
import Foundation
import Observation
import Speech

/// Push-to-talk dictation for the assistant composer. Speech is recognised on device whenever the language supports it
/// (`requiresOnDeviceRecognition`), so audio doesn't leave the iPhone; only the resulting text is sent when the user
/// taps Send.
@Observable
final class VoiceDictation {
    enum Status: Equatable {
        case idle, requesting, listening, denied, unavailable(String)
    }

    private(set) var status: Status = .idle
    private(set) var transcript = ""
    private(set) var level: Double = 0
    private(set) var isOnDevice = false

    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0

    var isListening: Bool { status == .listening }

    func toggle() async {
        if isListening { stop() } else { await start() }
    }

    func start() async {
        guard status != .listening, status != .requesting else { return }
        status = .requesting
        transcript = ""
        guard await Self.requestSpeechPermission() else { status = .denied; return }
        guard await AVAudioApplication.requestRecordPermission() else { status = .denied; return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else {
            status = .unavailable(String(localized: "Speech recognition isn't available right now."))
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            isOnDevice = recognizer.supportsOnDeviceRecognition
            request.requiresOnDeviceRecognition = isOnDevice
            let engine = AVAudioEngine()
            generation += 1
            let gen = generation
            Self.installTap(on: engine.inputNode, request: request) { [weak self] level in
                Task { @MainActor in if self?.generation == gen { self?.level = level } }
            }
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.request = request
            task = Self.recognize(recognizer, request: request) { [weak self] text, isFinal, failed in
                Task { @MainActor in
                    guard let self, self.generation == gen else { return }
                    if let text { self.transcript = text }
                    if isFinal || failed { self.stop() }
                }
            }
            status = .listening
        } catch {
            stop()
            status = .unavailable(error.localizedDescription)
        }
    }

    func stop() {
        generation += 1
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        engine = nil
        request = nil
        task = nil
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if status == .listening || status == .requesting { status = .idle }
    }

    func reset() {
        transcript = ""
        if case .unavailable = status { status = .idle }
        if status == .denied { status = .idle }
    }

    // Audio and recognition callbacks run on background queues: build them outside the main actor.

    nonisolated private static func installTap(on node: AVAudioInputNode, request: SFSpeechAudioBufferRecognitionRequest,
                                               level: @escaping @Sendable (Double) -> Void) {
        let format = node.outputFormat(forBus: 0)
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
            guard let data = buffer.floatChannelData?[0] else { return }
            let n = Int(buffer.frameLength)
            guard n > 0 else { return }
            var sum: Float = 0
            for i in stride(from: 0, to: n, by: 4) { sum += data[i] * data[i] }
            let rms = sqrt(sum / Float(max(1, n / 4)))
            level(Double(min(1, rms * 12)))
        }
    }

    nonisolated private static func recognize(_ recognizer: SFSpeechRecognizer, request: SFSpeechAudioBufferRecognitionRequest,
                                              update: @escaping @Sendable (String?, Bool, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            update(result?.bestTranscription.formattedString, result?.isFinal ?? false, error != nil && result == nil)
        }
    }

    nonisolated private static func requestSpeechPermission() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .denied, .restricted: return false
        default:
            return await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
            }
        }
    }
}
