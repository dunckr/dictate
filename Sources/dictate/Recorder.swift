import AVFoundation

/// Records the default input as 16 kHz mono floats, in memory.
/// The audio thread and main share it: `samples` is behind `lock`, and
/// `converter` and `onLevel` are only set before `start`.
final class Recorder: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let target = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Double(Engine.sampleRate),
        channels: 1,
        interleaved: false
    )!
    private var converter: AVAudioConverter?
    private var samples: [Float] = []
    private let lock = NSLock()

    /// Called on the main queue with a 0...1 level, about 15 times a second.
    var onLevel: ((Float) -> Void)?

    func start() throws {
        lock.withLock { samples = [] }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        converter = AVAudioConverter(from: format, to: target)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.append(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    /// Stops the mic and returns everything recorded since `start`.
    func stop() -> [Float] {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        return lock.withLock { samples }
    }

    /// Everything recorded so far, without stopping.
    func snapshot() -> [Float] {
        lock.withLock { samples }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = out.floatChannelData?[0] else { return }
        let chunk = Array(UnsafeBufferPointer(start: data, count: Int(out.frameLength)))
        lock.withLock { samples += chunk }

        let rms = sqrt(chunk.reduce(0) { $0 + $1 * $1 } / Float(max(chunk.count, 1)))
        // Speech RMS sits around 0.01 to 0.2; a log scale makes quiet speech visible.
        let level = max(0, min(1, (20 * log10(max(rms, 1e-5)) + 50) / 40))
        DispatchQueue.main.async { [weak self] in self?.onLevel?(level) }
    }
}
