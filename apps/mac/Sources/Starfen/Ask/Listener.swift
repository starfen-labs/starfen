import AVFoundation
import StarfenKit
import Speech

/// Hears what the user says while they hold ⌥Space, and gives it to the Personal Agent when they let go.
@MainActor final class Listener {
    private let model: AppModel
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var hold: Task<Void, Never>?
    private(set) var isListening = false
    /// A press shorter than this is a tap, which opens the panel to type in.
    var patience: Duration = .milliseconds(320)
    var onTap: (() -> Void)?

    init(model: AppModel) {
        self.model = model
    }

    func pressed() {
        hold?.cancel()
        hold = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled else { return }
            await begin()
        }
    }

    func released() {
        let wasWaiting = hold != nil && !isListening
        hold?.cancel()
        hold = nil
        if isListening {
            finish()
        } else if wasWaiting {
            onTap?()
        }
    }

    private func begin() async {
        guard !isListening else { return }
        // Only on this Mac: what is said is never sent to a server to be understood.
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            say("This Mac can’t turn speech into words by itself. Tap ⌥Space and type instead.")
            return
        }
        guard await Self.mayListen() else {
            say("Starfen may not listen yet. Allow the microphone and speech in System Settings › Privacy.")
            return
        }
        // The key may be up again by the time the user has said yes.
        guard hold != nil, !Task.isCancelled else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else {
            say("No microphone is found.")
            return
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tap(into: request))
        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            say("The microphone didn’t start.")
            return
        }
        self.request = request
        isListening = true
        model.heard = ""
        task = Self.recognize(recognizer, request) { [weak self] words in
            Task { @MainActor in
                guard let self, self.isListening else { return }
                self.model.heard = words
            }
        }
    }

    // The system calls these from threads of its own, so they are made outside the main actor.
    nonisolated private static func tap(into request: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buffer, _ in request.append(buffer) }
    }

    nonisolated private static func recognize(
        _ recognizer: SFSpeechRecognizer, _ request: SFSpeechAudioBufferRecognitionRequest, heard: @escaping @Sendable (String) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, _ in
            if let words = result?.bestTranscription.formattedString { heard(words) }
        }
    }

    /// Lets go: what was heard goes to the Personal Agent, and nothing at all when nothing was.
    private func finish() {
        isListening = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        request = nil
        task = nil
        let words = (model.heard ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        model.heard = nil
        if !words.isEmpty { model.perform(.tell(words)) }
    }

    /// Tells the user on the Island why it doesn't listen, for a few seconds.
    private func say(_ text: String) {
        let word = Word(id: "listener", text: text, isNote: true)
        model.word = word
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if self?.model.word?.id == word.id { self?.model.word = nil }
        }
    }

    /// Asks once for the microphone and for speech. Later it only looks at what the user said then.
    nonisolated private static func mayListen() async -> Bool {
        let speech = await withCheckedContinuation { (next: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { next.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }
}
