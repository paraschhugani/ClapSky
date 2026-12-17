import AVFAudio
import Foundation

let args = CommandLine.arguments
let folder = URL(fileURLWithPath: args[1])
let rate = Double(args[2])!
let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
let wake = try WakePhrase(rate: rate, folder: folder)
var hits = 0, positives = 0, negatives = 0, falseHits = 0, duplicates = 0, claps = 0
for path in args.dropFirst(3) {
    let url = URL(fileURLWithPath: path)
    let file = try AVAudioFile(forReading: url)
    precondition(file.processingFormat.sampleRate == 16_000 && file.length > 2000)
    let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: source)
    let signal = source.floatChannelData![0]
    var detector = ClapDetector(sampleRate: rate, sensitivity: .high, clapCount: 1)
    let frames = Int((Double(file.length)/16000 + 2.8)*rate)
    let name = url.lastPathComponent
    let expected = name.hasSuffix("-Hey Skydive.wav") || name.hasSuffix("-Hey Sky Dive.wav")
    var events = 0, clapCount = 0
    let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
    buf.frameLength = 512
    for start in stride(from: 0, to: frames, by: 512) {
        let dest = buf.floatChannelData![0]
        for i in 0..<512 {
            let x = (Double(start + i)/rate - 0.9)*16000
            let k = Int(x)
            if x >= 0 && k+1 < Int(file.length) {
                dest[i] = signal[k] + (signal[k+1]-signal[k])*Float(x-Double(k))
            } else { dest[i]=0 }
        }
        if try wake.accept(buf) { events+=1 }
        if detector.consume(dest, count:512, stride:1) { clapCount+=1 }
    }
    if expected { positives+=1; if events>0 {hits+=1} }
    else { negatives+=1; if events>0 {falseHits+=1} }
    if events>1 {duplicates+=1}
    if clapCount>0 { claps+=1 }
    if events != (expected ? 1 : 0) { print("Keyword events \(events) for \(name)") }
}
print("Rate \(Int(rate)), wake \(hits)/\(positives), false starts \(falseHits)/\(negatives), duplicates \(duplicates), clips also matching clap \(claps)")
if hits == 0 || falseHits > 0 || duplicates > 0 { exit(1) }
