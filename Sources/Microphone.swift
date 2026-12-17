import AVFAudio

enum TriggerMode: Int, CaseIterable {
    case single, double, phrase, singleOrPhrase, doubleOrPhrase

    var title: String {
        switch self {
        case .single: return "One Clap"
        case .double: return "Two Claps"
        case .phrase: return "“Hey Skydive”"
        case .singleOrPhrase: return "One Clap or “Hey Skydive”"
        case .doubleOrPhrase: return "Two Claps or “Hey Skydive”"
        }
    }

    var usesPhrase: Bool { self != .single && self != .double }
    var clapCount: Int {
        switch self {
        case .phrase: return 0
        case .double, .doubleOrPhrase: return 2
        default: return 1
        }
    }
}

final class Microphone {
    enum Failure: Error { case noInput }
    enum Event { case clap, phrase, keywordError }

    private let engine = AVAudioEngine()
    private var hasTap = false

    func start(sensitivity: Sensitivity, mode: TriggerMode, detected: @escaping (Event) -> Void) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, format.commonFormat == .pcmFormatFloat32 else {
            throw Failure.noInput
        }

        // AVAudioEngine delivers tap buffers serially. Only this tap owns the detector.
        let keyword = mode.usesPhrase ? try WakePhrase(rate: format.sampleRate) : nil
        var detector = ClapDetector(sampleRate: format.sampleRate, sensitivity: sensitivity, clapCount: mode.clapCount)
        let report: (Bool) -> Void = { detected($0 ? .phrase : .keywordError) }
        input.installTap(onBus: 0, bufferSize: 512, format: nil) { buffer, _ in
            if mode.clapCount > 0, let samples = buffer.floatChannelData?.pointee,
               detector.consume(samples, count: Int(buffer.frameLength), stride: buffer.stride) {
                DispatchQueue.main.async { detected(.clap) }
            } else {
                keyword?.enqueue(buffer, report: report)
            }
        }
        hasTap = true
        do {
            try engine.start()
        } catch {
            stop()
            throw error
        }
    }

    func observeInputChanges(_ change: @escaping () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                               queue: nil) { _ in
            // Leave the audio notification thread before shutting down the engine.
            DispatchQueue.main.async(execute: change)
        }
    }

    func stop() {
        guard hasTap else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        hasTap = false
    }

    deinit { stop() }
}
