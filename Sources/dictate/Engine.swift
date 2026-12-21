import AVFoundation
import FluidAudio

/// Speech to text: VAD trim, then Parakeet. Both models stay loaded.
actor Engine {
    static let sampleRate = 16_000

    let modelName: String
    private var asr: AsrManager?
    private var vad: VadManager?

    init(model: String) { modelName = model }

    static func version(for name: String) throws -> AsrModelVersion {
        switch name {
        case "parakeet-v2": return .v2
        case "parakeet-v3": return .v3
        case "parakeet-ultra": return .ultra
        case "bark3": return .bark3
        case "bark3-clean": return .bark3Clean
        default: throw EngineError.unknownModel(name)
        }
    }

    func load() async throws {
        let models = try await AsrModels.downloadAndLoad(version: try Self.version(for: modelName))
        let asr = AsrManager(config: .default)
        try await asr.loadModels(models)
        self.asr = asr
        vad = try await VadManager()
    }

    /// Cuts silence from both ends. Returns nil when there is less than
    /// `minSpeech` seconds of speech in total.
    func speech(in samples: [Float], minSpeech: TimeInterval) async throws -> [Float]? {
        guard let vad else { throw EngineError.notLoaded }
        let segments = try await vad.segmentSpeech(samples)
        let spoken = segments.reduce(0) { $0 + $1.duration }
        guard let first = segments.first, let last = segments.last, spoken >= minSpeech else { return nil }
        let start = max(0, first.startSample(sampleRate: Self.sampleRate))
        let end = min(samples.count, last.endSample(sampleRate: Self.sampleRate))
        return start < end ? Array(samples[start..<end]) : nil
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        try await transcribeDetailed(samples).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func transcribeDetailed(_ samples: [Float]) async throws -> ASRResult {
        guard let asr else { throw EngineError.notLoaded }
        // Parakeet wants at least a second of audio.
        var padded = samples
        if padded.count < Self.sampleRate { padded += [Float](repeating: 0, count: Self.sampleRate - padded.count) }
        var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        return try await asr.transcribe(padded, decoderState: &state)
    }

    /// End time in seconds of each word, from the token timings.
    static func wordEndTimes(_ result: ASRResult) -> [TimeInterval] {
        var ends: [TimeInterval] = []
        for token in result.tokenTimings ?? [] {
            let startsWord = token.token.hasPrefix("▁") || token.token.hasPrefix(" ")
            if startsWord || ends.isEmpty { ends.append(token.endTime) } else { ends[ends.count - 1] = token.endTime }
        }
        return ends
    }

    static func writeWav(_ samples: [Float], to url: URL) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            buffer.floatChannelData![0].update(from: src.baseAddress!, count: samples.count)
        }
        try file.write(from: buffer)
    }

    static func readWav(_ url: URL) throws -> [Float] {
        try AudioConverter().resampleAudioFile(url)
    }
}

enum EngineError: LocalizedError {
    case unknownModel(String)
    case notLoaded

    var errorDescription: String? {
        switch self {
        case .unknownModel(let name):
            return "Unknown model \"\(name)\". Use parakeet-v2, parakeet-v3, parakeet-ultra, bark3 or bark3-clean."
        case .notLoaded: return "Model is still loading"
        }
    }
}
