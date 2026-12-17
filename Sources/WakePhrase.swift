import AVFAudio
import Foundation

// One instance per capture session. The model never receives Skydive replies or files.
final class WakePhrase {
    enum Failure: Error { case modelUnavailable, unsupportedFormat, decoding }
    private let model: OpaquePointer
    private let input: AVAudioFormat
    private let output: AVAudioFormat
    private let converter: AVAudioConverter?
    private let queue = DispatchQueue(label: "ClapSky.keyword", qos: .userInitiated)
    private let slots = DispatchSemaphore(value: 8)
    private var failed = false

    init(rate: Double, folder: URL? = Bundle.main.resourceURL?.appendingPathComponent("Wake")) throws {
        guard let input = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let output = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1) else {
            throw Failure.unsupportedFormat
        }
        self.input = input
        self.output = output
        if rate != 16_000 {
            guard let c = AVAudioConverter(from: input, to: output) else { throw Failure.unsupportedFormat }
            c.primeMethod = .none
            converter = c
        } else {
            converter = nil
        }
        guard let folder, let handle = cs_wake_create(folder.path) else { throw Failure.modelUnavailable }
        model = handle
    }

    deinit { cs_wake_destroy(model) }

    // Copy only the first mic channel. Never block the audio tap on model work.
    func enqueue(_ buffer: AVAudioPCMBuffer, report: @escaping (Bool) -> Void) {
        guard let samples = buffer.floatChannelData?.pointee, buffer.frameLength > 0,
              slots.wait(timeout: .now()) == .success else { return }
        guard let copy = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: buffer.frameLength) else {
            slots.signal()
            return
        }
        copy.frameLength = buffer.frameLength
        let dst = copy.floatChannelData![0]
        if buffer.stride == 1 {
            dst.update(from: samples, count: Int(buffer.frameLength))
        } else {
            for i in 0..<Int(buffer.frameLength) { dst[i] = samples[i * buffer.stride] }
        }
        queue.async { [self] in
            defer { slots.signal() }
            guard !failed else { return }
            do {
                if try accept(copy) { DispatchQueue.main.async { report(true) } }
            } catch {
                failed = true
                DispatchQueue.main.async { report(false) }
            }
        }
    }

    // Called serially on the worker. Tests feed the same path from local fixtures.
    func accept(_ buffer: AVAudioPCMBuffer) throws -> Bool {
        guard let converter else { return try decode(buffer) }
        let size = AVAudioFrameCount(ceil(Double(buffer.frameLength) * output.sampleRate / input.sampleRate)) + 128
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: size) else {
            throw Failure.unsupportedFormat
        }
        var used = false
        var error: NSError?
        let status = converter.convert(to: converted, error: &error) { _, state in
            if used { state.pointee = .noDataNow; return nil }
            used = true
            state.pointee = .haveData
            return buffer
        }
        guard status != .error, error == nil else { throw Failure.decoding }
        return try decode(converted)
    }

    private func decode(_ buffer: AVAudioPCMBuffer) throws -> Bool {
        guard buffer.frameLength > 0 else { return false }
        let result = cs_wake_accept(model, buffer.floatChannelData![0], Int32(buffer.frameLength))
        guard result >= 0 else { throw Failure.decoding }
        return result == 1
    }
}
