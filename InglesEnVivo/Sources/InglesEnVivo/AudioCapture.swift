import AVFoundation
import CoreGraphics
import ScreenCaptureKit

enum AudioPacket: Sendable {
    case samples(Data)
    /// The other person is heard again after a short pause, or for the first time. Only used locally:
    /// a question stays open while they keep talking.
    case speechStarted
    /// A short pause: the speaker may have finished. Only used locally, to start an answer early.
    case pause(ContinuousClock.Instant)
    /// Silence follows. Carries the moment the last audible chunk arrived.
    case endOfSpeech(ContinuousClock.Instant)
}

@MainActor
final class AudioCapture {
    typealias Packets = AsyncThrowingStream<AudioPacket, Error>
    let packets: Packets
    private let output: AudioOutput
    private var stream: SCStream?

    /// `onLevel` receives the loudness of the other person's audio, 0 to 1, ten times per second.
    init(onLevel: @escaping @Sendable (Float) -> Void = { _ in }) {
        let (packets, continuation) = Packets.makeStream(bufferingPolicy: .bufferingNewest(100))
        self.packets = packets
        output = AudioOutput(continuation, onLevel: onLevel)
    }

    static func checkPermission() throws {
        if !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() {
            throw AssistantError.permission
        }
    }

    /// Captures what one app plays, or everything the Mac plays when `bundleID` is `AudioSource.systemID`.
    /// The sound is taken before it reaches the speakers or headphones, and never includes the microphone.
    func start(bundleID: String) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
                ?? content.displays.first else { throw AssistantError.noDisplay }
        let filter: SCContentFilter
        if bundleID == AudioSource.systemID {
            filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
        } else {
            guard let source = content.applications.first(where: { $0.bundleIdentifier == bundleID }) else {
                throw AssistantError.missingSource
            }
            filter = SCContentFilter(display: display, including: [source], exceptingWindows: [])
        }
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.captureMicrophone = false
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 16_000
        config.channelCount = 1
        config.width = 64
        config.height = 64
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let stream = SCStream(filter: filter, configuration: config, delegate: output)
        try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: output.queue)
        self.stream = stream
        try await stream.startCapture()
        try Task.checkCancellation()
    }

    func stop() async {
        output.finish()
        if let stream {
            self.stream = nil
            try? await stream.stopCapture()
        }
    }
}

private final class AudioOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "InglesEnVivo.audio")
    private let continuation: AudioCapture.Packets.Continuation
    private let onLevel: @Sendable (Float) -> Void
    private let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                       channels: 1, interleaved: true)!
    /// Silence after which the transcriber settles what it heard. Gemini finalizes the transcript as soon
    /// as it receives audioStreamEnd, so this wait is most of the delay between the last word and the
    /// transcript. It does not end the question: AssistantModel waits for the user's pause tolerance.
    private static let endOfTurn = Duration.milliseconds(450)
    /// After this much silence the app already starts an answer from the provisional transcript.
    private static let shortPause = Duration.milliseconds(200)
    // ScreenCaptureKit calls the audio output on queue. The silence callback also runs there.
    private var converter: AVAudioConverter?
    private var pending = Data()
    private var preRoll = Data()
    private var speechActive = false
    private var pauseSent = false
    private var lastAudible = ContinuousClock.now
    private var silenceTimer: DispatchSourceTimer?

    init(_ continuation: AudioCapture.Packets.Continuation, onLevel: @escaping @Sendable (Float) -> Void) {
        self.continuation = continuation
        self.onLevel = onLevel
    }

    func finish() {
        continuation.finish()
        queue.async { [self] in
            silenceTimer?.cancel()
            silenceTimer = nil
            pending.removeAll()
            preRoll.removeAll()
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        continuation.finish(throwing: error)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sample.isValid, sample.dataReadiness == .ready,
              sample.numSamples > 0 else { return }
        guard let bytes = pcm(from: sample) else {
            continuation.finish(throwing: AssistantError.audioFormat)
            return
        }
        pending.append(bytes)
        while pending.count >= 3_200 {
            let chunk = Data(pending.prefix(3_200))
            pending.removeFirst(3_200)
            handle(chunk)
        }
    }

    private func pcm(from sample: CMSampleBuffer) -> Data? {
        guard let description = sample.formatDescription else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sample.numSamples)) else {
            return nil
        }
        input.frameLength = input.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sample, at: 0, frameCount: Int32(input.frameLength), into: input.mutableAudioBufferList
        ) == noErr else { return nil }

        if converter?.inputFormat != format {
            converter = AVAudioConverter(from: format, to: target)
        }
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * target.sampleRate / format.sampleRate)) + 64
        guard let converter, let converted = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity)
        else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return input
        }
        guard status != .error, error == nil, let samples = converted.int16ChannelData?[0] else { return nil }
        return Data(bytes: samples, count: Int(converted.frameLength) * 2)
    }

    private func handle(_ chunk: Data) {
        let meanSquare = chunk.withUnsafeBytes { bytes in
            let samples = bytes.bindMemory(to: Int16.self)
            return samples.reduce(0.0) { total, sample in
                total + Double(sample) * Double(sample)
            } / Double(max(samples.count, 1))
        }
        // -60 dBFS and below shows as empty, 0 dBFS as full.
        let decibels = 10 * log10(max(meanSquare, 1) / (32_768.0 * 32_768.0))
        onLevel(Float(min(max((decibels + 60) / 60, 0), 1)))
        let audible = meanSquare > 60 * 60

        if audible {
            if pauseSent || !speechActive { emit(.speechStarted) }
            lastAudible = .now
            pauseSent = false
            if !speechActive {
                speechActive = true
                if !preRoll.isEmpty { emit(.samples(preRoll)) }
                preRoll.removeAll()
                startSilenceTimer()
            }
        }
        if speechActive {
            emit(.samples(chunk))
        } else {
            preRoll = chunk
        }
    }

    private func startSilenceTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(200), repeating: .milliseconds(50), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let silence = lastAudible.duration(to: .now)
            if silence >= Self.shortPause, !pauseSent {
                pauseSent = true
                emit(.pause(lastAudible))
            }
            guard silence >= Self.endOfTurn else { return }
            speechActive = false
            emit(.endOfSpeech(lastAudible))
            silenceTimer?.cancel()
            silenceTimer = nil
        }
        silenceTimer = timer
        timer.resume()
    }

    private func emit(_ packet: AudioPacket) {
        // While a connection is replaced the oldest audio gives way; the capture itself keeps running.
        continuation.yield(packet)
    }
}
