import AVFoundation
import Combine
import Speech

@MainActor
final class Voice: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    enum Phase { case idle, requesting, listening, finishing }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var transcript = ""
    @Published private(set) var speaking = false
    @Published private(set) var problem: String?
    @Published private(set) var denied = false

    private let synth = AVSpeechSynthesizer()
    private var utterance: AVSpeechUtterance?
    private var afterSpeech: (() -> Void)?
    private var recognizer: SFSpeechRecognizer?
    private var engine: AVAudioEngine?
    private var audioRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var timeout: Task<Void, Never>?
    private var silence: Task<Void, Never>?
    private var sessionID = UUID()
    private var submit: ((String) -> Void)?

    override init() {
        super.init()
        synth.usesApplicationAudioSession = false
        synth.delegate = self
    }

    func begin(onResult: @escaping (String) -> Void) {
        guard phase == .idle else { return }
        stopSpeaking()
        problem = nil
        denied = false
        transcript = ""
        phase = .requesting
        submit = onResult
        let id = UUID()
        sessionID = id
        Task {
            let authorized = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
            guard id == sessionID else { return }
            guard authorized else {
                denied = true
                fail("语音识别未获授权。请在设置中允许，或使用键盘输入。")
                return
            }
            let microphone = await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { allowed in
                    continuation.resume(returning: allowed)
                }
            }
            guard id == sessionID else { return }
            guard microphone else {
                denied = true
                fail("麦克风未获授权。请在设置中允许，或使用键盘输入。")
                return
            }
            do { try listen(id) }
            catch { fail("麦克风暂时不可用，请结束通话或检查音频设备后重试。") }
        }
    }

    // The audio tap is invoked on an audio thread, outside the main actor.
    private nonisolated static func installTap(_ input: AVAudioInputNode, format: AVAudioFormat,
                                               request: SFSpeechAudioBufferRecognitionRequest) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    private func listen(_ id: UUID) throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable else {
            fail("普通话识别暂不可用，请检查网络或使用键盘输入。")
            return
        }
        self.recognizer = recognizer
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail("没有可用的麦克风。")
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        audioRequest = request
        Self.installTap(input, format: format, request: request)
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            let failed = error != nil
            Task { @MainActor in
                guard let self, self.sessionID == id else { return }
                if let text, !text.isEmpty, text != self.transcript {
                    self.transcript = text
                    if self.phase == .listening { self.resetSilenceTimer() }
                }
                if final { self.complete() }
                else if failed { self.fail("语音识别中断，请重试或用键盘确认文字。") }
            }
        }
        engine.prepare()
        try engine.start()
        phase = .listening
        timeout = Task {
            try? await Task.sleep(for: .seconds(55))
            if !Task.isCancelled { finish() }
        }
    }

    private func resetSilenceTimer() {
        silence?.cancel()
        silence = Task {
            try? await Task.sleep(for: .milliseconds(2400))
            if !Task.isCancelled { finish() }
        }
    }

    func finish() {
        guard phase == .listening else { return }
        phase = .finishing
        silence?.cancel()
        timeout?.cancel()
        releaseMicrophone()
        timeout = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { complete() }
        }
    }

    private func releaseMicrophone() {
        guard let engine else { return }
        engine.stop()
        if let audioRequest {
            engine.inputNode.removeTap(onBus: 0)
            audioRequest.endAudio()
        }
        audioRequest = nil
        self.engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func complete() {
        let value = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            fail("没有听清，请再说一次。")
            return
        }
        let handler = submit
        cancel()
        handler?(value)
    }

    private func fail(_ message: String) {
        let draft = transcript
        cancel()
        transcript = draft
        problem = message
    }

    func cancel() {
        sessionID = UUID() // Ignore late recognition and permission callbacks.
        silence?.cancel()
        timeout?.cancel()
        releaseMicrophone()
        recognition?.cancel()
        recognition = nil
        recognizer = nil
        submit = nil
        phase = .idle
        transcript = ""
        problem = nil
    }

    func speak(_ text: String, onFinish: (() -> Void)? = nil) {
        guard phase == .idle else { return }
        stopSpeaking()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        self.utterance = utterance
        afterSpeech = onFinish
        speaking = true
        synth.speak(utterance)
    }

    func stopSpeaking() {
        afterSpeech = nil
        utterance = nil
        speaking = false
        synth.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                      didFinish utterance: AVSpeechUtterance) {
        clearPlayback(ObjectIdentifier(utterance), finished: true)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                      didCancel utterance: AVSpeechUtterance) {
        clearPlayback(ObjectIdentifier(utterance), finished: false)
    }

    private nonisolated func clearPlayback(_ id: ObjectIdentifier, finished: Bool) {
        Task { @MainActor in
            if let current = self.utterance, ObjectIdentifier(current) == id {
                self.speaking = false
                self.utterance = nil
                let callback = self.afterSpeech
                self.afterSpeech = nil
                if finished { callback?() }
            }
        }
    }
}
