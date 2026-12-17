import Foundation

var failures = 0
var checks = 0
var seed: UInt64 = 10
func noise() -> Float {
    seed = 2862933555777941757 &* seed &+ 3037000493
    return Float(Int32(bitPattern: UInt32(truncatingIfNeeded: seed >> 32))) / Float(Int32.max)
}
func sampleClap(_ t: Double) -> Float {
    guard t >= 0, t < 0.11 else { return 0 }
    let broadband = noise() * 0.79
    let resonance = Float(sin(t * 2 * .pi * 1_240)) * 0.21
    return (broadband + resonance) * Float(exp(-t / 0.015))
}
func evaluate(_ label: String, rate: Double, count: Int = 1, sensitivity: Sensitivity = .balanced,
              expected: Int, signal: (Double) -> Float) {
    var detector = ClapDetector(sampleRate: rate, sensitivity: sensitivity, clapCount: count)
    let audio: [Float] = (0..<Int(rate * 2.6)).map { index in
        signal(Double(index) / rate) + noise() * 0.003
    }
    let blocks = [29, 512, 300, 1_024, 183]
    var offset = 0
    var block = 0
    var triggers = 0
    audio.withUnsafeBufferPointer { buffer in
        while offset < buffer.count {
            let length = min(blocks[block % blocks.count], buffer.count - offset)
            if detector.consume(buffer.baseAddress! + offset, count: length, stride: 1) {
                triggers += 1
            }
            offset += length
            block += 1
        }
    }
    checks += 1
    if triggers != expected {
        failures += 1
        print("FAIL \(label) @ \(Int(rate)) Hz: expected \(expected), received \(triggers)")
    }
}
for rate in [16_000.0, 44_100, 48_000, 96_000] {
    for offset in [0.470, 0.473, 0.476, 0.479, 0.482, 0.485] {
        evaluate("single clap", rate: rate, expected: 1) { sampleClap($0 - offset) }
        evaluate("double clap", rate: rate, count: 2, expected: 1) {
            sampleClap($0 - offset) + sampleClap($0 - offset - 0.32)
        }
    }
    evaluate("one clap in double mode", rate: rate, count: 2, expected: 0) { sampleClap($0 - 0.4) }
    evaluate("double mode timeout", rate: rate, count: 2, expected: 0) {
        sampleClap($0 - 0.4) + sampleClap($0 - 1.18)
    }
    evaluate("single mode suppresses rapid repeats", rate: rate, expected: 2) {
        sampleClap($0 - 0.4) + sampleClap($0 - 0.68) + sampleClap($0 - 1.7)
    }
    evaluate("background", rate: rate, expected: 0) { _ in 0 }
    evaluate("low pitched thump", rate: rate, expected: 0) { t in
        let elapsed = t - 0.51
        return elapsed < 0 ? 0 : Float(sin(2 * .pi * elapsed * 95) * exp(-elapsed / 0.017) * 0.9)
    }
    evaluate("voiced burst", rate: rate, expected: 0) { t in
        guard t > 0.51, t < 0.9 else { return 0 }
        return Float(0.50 * sin(2 * .pi * t * 180) + 0.16 * sin(2 * .pi * t * 920))
    }
    evaluate("sustained broadband sound", rate: rate, expected: 0) { t in
        t > 0.51 && t < 1.2 ? noise() * 0.38 : 0
    }
    evaluate("soft clap, high sensitivity", rate: rate, sensitivity: .high, expected: 1) { sampleClap($0 - 0.4) * 0.09 }
    evaluate("soft clap, low sensitivity", rate: rate, sensitivity: .low, expected: 0) { sampleClap($0 - 0.4) * 0.09 }
}
let rate = 48_000.0
var stereo = ClapDetector(sampleRate: rate, sensitivity: .balanced, clapCount: 1)
var stereoTriggers = 0
var stereoFrames: [Float] = []
for index in 0..<Int(rate) {
    stereoFrames.append(sampleClap(Double(index) / rate - 0.4))
    stereoFrames.append(noise() * 0.5)
}
stereoFrames.withUnsafeBufferPointer { buffer in
    for index in stride(from: 0, to: Int(rate), by: 400) {
        if stereo.consume(buffer.baseAddress! + index * 2, count: 400, stride: 2) { stereoTriggers += 1 }
    }
}
checks += 1
if stereoTriggers != 1 {
    print("FAIL stereo stride: \(stereoTriggers) triggers")
    failures += 1
}
print("\(checks - failures)/\(checks) detector cases passed")
exit(failures > 0 ? 1 : 0)
