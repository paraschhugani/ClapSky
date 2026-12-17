import Foundation
import AVFAudio

let args = CommandLine.arguments
let modelFolder = URL(fileURLWithPath: args[1])
let rate = 48_000.0
let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
block.frameLength = 512
for arg in args.dropFirst(2) {
    let phrase = try WakePhrase(rate: rate, folder: modelFolder)
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: arg))
    let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    precondition(file.processingFormat.sampleRate==16000 && file.length>2400)
    try file.read(into: source)
    let samples = source.floatChannelData![0]
    let sampleCount = Int(file.length)*3 + 110_400
    var events = 0
    var failures = 0
    let initial = ProcessInfo.processInfo.systemUptime
    for start in stride(from: 0, to: sampleCount, by: 512) {
        for i in 0..<512 {
            let x = Double(start+i-24000)/3
            let k = Int(x)
            block.floatChannelData![0][i] = x >= 0 && k+1 < Int(file.length)
                ? samples[k]+(samples[k+1]-samples[k])*Float(x-Double(k)) : 0
        }
        phrase.enqueue(block) { matched in
            if matched { events += 1 } else { failures += 1 }
        }
        let delay = initial+Double(start+512)/rate-ProcessInfo.processInfo.systemUptime
        if delay>0 { RunLoop.current.run(until: Date(timeIntervalSinceNow:delay)) }
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow:0.2))
    let expected = arg.hasSuffix("-Hey Skydive.wav") ? 1 : 0
    print(URL(fileURLWithPath:arg).lastPathComponent, "events",events,"errors",failures)
    if events != expected || failures > 0 { exit(1) }
}
print("Real-time audio queue and fresh-stream checks passed.")
