#if HIVE2 && os(iOS)
import AVFoundation
import Speech

// iOS speech adapters behind the Foundation-only conversation: AVSpeechSynthesizer
// out, SpeechAnalyzer (iOS 26) or SFSpeechRecognizer in, and an audio session held
// only while a conversation is active.
//
// Written without a Swift toolchain on hand: see the PR for what was not compiled.

enum VoiceListenResult: Equatable {
    case heard(String)
    case silence
    case failed(String)
}

enum VoiceSpeechError: LocalizedError {
    case noAudioFormat, noMicrophone, unavailable

    var errorDescription: String? {
        switch self {
        case .noAudioFormat: return "Speech recognition could not use the microphone format."
        case .noMicrophone: return "No microphone input."
        case .unavailable: return "Speech recognition isn't available."
        }
    }
}

// MARK: - Audio session

/// playAndRecord, default mode, no mixing. Active only between `begin` and `end`, so
/// other audio resumes the moment the conversation is over. A call, Siri or any other
/// interruption is reported once and ends the turn; the session is never re-activated.
@MainActor
final class VoiceAudioSession {
    private static var activeCount = 0
    static var isAnyActive: Bool { activeCount > 0 }

    private var observer: NSObjectProtocol?
    private(set) var isActive = false

    func begin(onInterruption: @escaping @MainActor () -> Void) throws {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetooth, .defaultToSpeaker])
        try session.setActive(true)
        if !isActive {
            isActive = true
            Self.activeCount += 1
        }
        observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor in onInterruption() }
        }
    }

    func end() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        guard isActive else { return }
        isActive = false
        Self.activeCount = max(0, Self.activeCount - 1)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - Output

@MainActor
final class VoiceSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var continuation: CheckedContinuation<Void, Never>?
    private var current: AVSpeechUtterance?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Returns when the text has been spoken, or when `stop()` cuts it off.
    func speak(_ text: String) async {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        current = utterance
        await withCheckedContinuation { (waiting: CheckedContinuation<Void, Never>) in
            continuation = waiting
            synthesizer.speak(utterance)
        }
    }

    func stop() {
        current = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        resume()
    }

    private func resume() {
        let waiting = continuation
        continuation = nil
        waiting?.resume()
    }

    private func finished(_ utterance: AVSpeechUtterance) {
        // A cancelled utterance reports late; it must not release the next one.
        guard utterance === current else { return }
        current = nil
        resume()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished(utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished(utterance) }
    }
}

// MARK: - Transcription back ends

/// Turns microphone buffers into a running transcript.
protocol VoiceTranscription: AnyObject {
    /// Names to listen for (agents, projects), so "Sol" isn't heard as "soul".
    var contextualStrings: [String] { get set }
    func start(inputFormat: AVAudioFormat, onText: @escaping @Sendable (String) -> Void) async throws
    func append(_ buffer: AVAudioPCMBuffer)
    func stop() async
}

/// SFSpeechRecognizer. `requiresOnDeviceRecognition` is set only when the recognizer
/// reported it can, so audio never leaves the device when the screen says it doesn't.
final class RecognizerTranscription: VoiceTranscription {
    private let recognizer: SFSpeechRecognizer
    private let onDevice: Bool
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?
    var contextualStrings: [String] = []

    init?(locale: Locale, onDevice: Bool) {
        guard let recognizer = SFSpeechRecognizer(locale: locale) else { return nil }
        self.recognizer = recognizer
        self.onDevice = onDevice
    }

    func start(inputFormat: AVAudioFormat, onText: @escaping @Sendable (String) -> Void) async throws {
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if onDevice { request.requiresOnDeviceRecognition = true }
        if !contextualStrings.isEmpty { request.contextualStrings = contextualStrings }
        task = recognizer.recognitionTask(with: request) { result, _ in
            if let result { onText(result.bestTranscription.formattedString) }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) { request.append(buffer) }

    func stop() async {
        request.endAudio()
        task?.cancel()
        task = nil
    }
}

#if compiler(>=6.2)
/// iOS 26 SpeechAnalyzer with a SpeechTranscriber. Always on-device; used only when
/// the language model is already installed (see `VoiceSpeechSetup`).
@available(iOS 26.0, *)
final class AnalyzerTranscription: VoiceTranscription {
    private let locale: Locale
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var converter: AVAudioConverter?
    private var targetFormat: AVAudioFormat?
    private var results: Task<Void, Never>?
    var contextualStrings: [String] = []

    init(locale: Locale) { self.locale = locale }

    func start(inputFormat: AVAudioFormat, onText: @escaping @Sendable (String) -> Void) async throws {
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults], attributeOptions: [])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]),
              let converter = AVAudioConverter(from: inputFormat, to: format) else {
            throw VoiceSpeechError.noAudioFormat
        }
        self.converter = converter
        targetFormat = format
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        if !contextualStrings.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = contextualStrings
            try? await analyzer.setContext(context)
        }
        let (sequence, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        input = continuation
        // Volatile results replace the previous guess; final ones are kept.
        results = Task {
            var settled = ""
            do {
                for try await result in transcriber.results {
                    let piece = String(result.text.characters)
                    if result.isFinal {
                        settled = (settled + " " + piece).trimmingCharacters(in: .whitespaces)
                        onText(settled)
                    } else {
                        onText((settled + " " + piece).trimmingCharacters(in: .whitespaces))
                    }
                }
            } catch {}
        }
        try await analyzer.start(inputSequence: sequence)
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter, let targetFormat, let input else { return }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
        var supplied = false
        var failure: NSError?
        converter.convert(to: converted, error: &failure) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        if failure == nil, converted.frameLength > 0 { input.yield(AnalyzerInput(buffer: converted)) }
    }

    func stop() async {
        input?.finish()
        input = nil
        results?.cancel()
        results = nil
        await analyzer?.cancelAndFinishNow()
        analyzer = nil
    }
}
#endif

// MARK: - Capabilities

struct VoiceSpeechSetup {
    let plan: VoiceRecognizerPlan
    let capabilities: VoiceSpeechCapabilities
    /// The locale SpeechTranscriber supports for the device language, when it will be used.
    let analyzerLocale: Locale?

    /// Reads authorisation, device and language support. With `requestAccess` it asks for
    /// microphone and speech-recognition permission first (only the Talk button does).
    @MainActor
    static func detect(locale: Locale = .current, requestAccess: Bool) async -> VoiceSpeechSetup {
        var microphone: VoicePermission
        switch AVAudioApplication.shared.recordPermission {
        case .granted: microphone = .authorized
        case .denied: microphone = .denied
        default: microphone = .notDetermined
        }
        if microphone == .notDetermined, requestAccess {
            microphone = await AVAudioApplication.requestRecordPermission() ? .authorized : .denied
        }

        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined, requestAccess {
            status = await withCheckedContinuation { (waiting: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
                SFSpeechRecognizer.requestAuthorization { waiting.resume(returning: $0) }
            }
        }
        let speech: VoicePermission
        switch status {
        case .authorized: speech = .authorized
        case .notDetermined: speech = .notDetermined
        default: speech = .denied
        }

        let recognizer = SFSpeechRecognizer(locale: locale)
        var analyzerAvailable = false
        var analyzerInstalled = false
        var analyzerLocale: Locale?
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            analyzerAvailable = SpeechTranscriber.isAvailable
            if analyzerAvailable, let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
                let installed = await SpeechTranscriber.installedLocales
                analyzerInstalled = installed.contains { $0.identifier(.bcp47) == supported.identifier(.bcp47) }
                analyzerLocale = supported
            }
        }
        #endif
        let capabilities = VoiceSpeechCapabilities(
            microphone: microphone, speechRecognition: speech,
            analyzerAvailable: analyzerAvailable, analyzerLocaleInstalled: analyzerInstalled,
            recognizerSupportsLocale: recognizer != nil, recognizerAvailable: recognizer?.isAvailable ?? false,
            recognizerOnDevice: recognizer?.supportsOnDeviceRecognition ?? false)
        return VoiceSpeechSetup(plan: VoiceRecognizerPlan.choose(capabilities), capabilities: capabilities,
                                analyzerLocale: analyzerLocale)
    }
}

// MARK: - Input

/// Listens for one utterance. The audio engine runs only inside `listen`.
@MainActor
final class VoiceListener {
    private var endpointer: UtteranceEndpointer?
    private var finishRequested = false

    /// Take what has been heard so far and stop listening (the composer's Done button).
    func finishNow() { finishRequested = true }

    func listen(mode: VoiceListenMode, setup: VoiceSpeechSetup, locale: Locale = .current,
                contextualStrings: [String] = [], policy: VoiceListenPolicy? = nil) async -> VoiceListenResult {
        guard let transcription = Self.makeTranscription(setup, locale: locale) else {
            return .failed(VoiceSpeechError.unavailable.localizedDescription)
        }
        transcription.contextualStrings = contextualStrings
        finishRequested = false
        let engine = AVAudioEngine()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            return .failed(VoiceSpeechError.noMicrophone.localizedDescription)
        }
        endpointer = UtteranceEndpointer(policy: policy ?? .policy(for: mode), startedAt: Date())
        do {
            try await transcription.start(inputFormat: format) { [weak self] text in
                Task { @MainActor in self?.endpointer?.update(text: text, isFinal: false, at: Date()) }
            }
        } catch {
            await transcription.stop()
            return .failed(error.localizedDescription)
        }
        Self.installTap(on: engine.inputNode, format: format, into: transcription)
        engine.prepare()
        do { try engine.start() } catch {
            engine.inputNode.removeTap(onBus: 0)
            await transcription.stop()
            return .failed(error.localizedDescription)
        }

        var routeChanged = false
        let configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { _ in
            routeChanged = true
        }
        defer { NotificationCenter.default.removeObserver(configObserver) }

        var result = VoiceListenResult.silence
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            guard let endpointer else { break }
            if routeChanged || finishRequested {
                result = endpointer.text.isEmpty ? .silence : .heard(endpointer.text)
                break
            }
            switch endpointer.check(now: Date()) {
            case .waiting: continue
            case .finished(let text): result = .heard(text)
            case .timedOut: result = .silence
            }
            break
        }

        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        await transcription.stop()
        endpointer = nil
        return result
    }

    private static func makeTranscription(_ setup: VoiceSpeechSetup, locale: Locale) -> VoiceTranscription? {
        switch setup.plan {
        case .speechAnalyzer:
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) { return AnalyzerTranscription(locale: setup.analyzerLocale ?? locale) }
            #endif
            return nil
        case .recognizer(let onDevice):
            return RecognizerTranscription(locale: locale, onDevice: onDevice)
        case .unavailable:
            return nil
        }
    }

    /// Built outside the main actor: the tap runs on the audio thread.
    nonisolated private static func installTap(on node: AVAudioInputNode, format: AVAudioFormat, into transcription: VoiceTranscription) {
        node.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            transcription.append(buffer)
        }
    }
}
#endif
