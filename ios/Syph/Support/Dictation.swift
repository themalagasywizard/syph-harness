import AVFoundation
import Speech
import SwiftUI

/// The chat bar's mic: speech to text with Apple's recognizer, appended to the draft as you talk.
@MainActor @Observable
final class Dictation {
    private(set) var listening = false
    /// Set when the mic or speech recognition isn't allowed, to tell the user.
    var error: String?

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer()

    /// Starts listening; `onText` gets what was said so far, each time it changes.
    func start(onText: @escaping (String) -> Void) {
        guard !listening else { return }
        error = nil
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else { self.error = "Allow Speech Recognition for Syph in Settings to dictate."; return }
                AVAudioApplication.requestRecordPermission { ok in
                    Task { @MainActor in
                        guard ok else { self.error = "Allow the microphone for Syph in Settings to dictate."; return }
                        self.begin(onText: onText)
                    }
                }
            }
        }
    }

    private func begin(onText: @escaping (String) -> Void) {
        guard let recognizer, recognizer.isAvailable else { error = "Dictation isn't available right now."; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let req = SFSpeechAudioBufferRecognitionRequest()
            req.shouldReportPartialResults = true
            request = req
            let input = engine.inputNode
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in req.append(buffer) }
            engine.prepare()
            try engine.start()
            listening = true
            Haptic.tap()
            task = recognizer.recognitionTask(with: req) { [weak self] result, err in
                let text = result?.bestTranscription.formattedString
                let done = err != nil || (result?.isFinal ?? false)
                Task { @MainActor in
                    if let text { onText(text) }
                    if done { self?.stop() }
                }
            }
        } catch {
            self.error = "Couldn't start dictation: \(error.localizedDescription)"
            stop()
        }
    }

    func stop() {
        guard listening || request != nil else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        request = nil
        task = nil
        if listening { Haptic.soft() }
        listening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
