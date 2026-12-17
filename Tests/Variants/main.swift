import Foundation

var seed: UInt64 = 24081
func noise() -> Float {
    seed = 2862933555777941757 &* seed &+ 3037000493
    return Float(Int32(bitPattern: UInt32(truncatingIfNeeded: seed >> 32))) / Float(Int32.max)
}
var totals: [String: (ok:Int, cases:Int)] = [:]
func run(_ label: String, _ rate: Double, _ start: Double, _ expect:Int,
         level:Float=0.16, rise:Double=0.0006, decay:Double=0.022, background:Float=0.0025) {
    var detector = ClapDetector(sampleRate: rate, sensitivity: .high, clapCount: 1)
    let n = Int(rate * 0.76)
    var data = [Float](repeating:0,count:n)
    let amplitude = Double(level)
    var history: Double = 0
    let f = 2 * Double.pi
    for i in data.indices {
        let t = Double(i)/rate - start
        var y=0.0
        if t>=0 {
            let env = min(1,t/rise)*exp(-max(0,t-rise)/decay)
            let z = Double(noise())
            history = 0.61 * history + 0.39 * z
            switch label {
            case "hum": y = 0.10*sin(f*120*t)
            case "low thump": y = 0.65*env*sin(f*145*t)
            case "voiced": y = t<0.18 ? 0.16*sin(f*175*t) + 0.055*sin(f*700*t) : 0
            case "steady hiss": y = t<0.22 ? 0.30*z : 0
            case "impulse": y = t<1/rate ? 0.12 : 0
            case "noise": break
            case "muffled": y = amplitude*env*(0.72*sin(f*1600*t) + 0.20*history + 0.08*z)
            default: y = amplitude*env*(0.72*z + 0.28*sin(f*1500*t))
            }
        }
        data[i] = Float(y) + noise()*background
    }
    var hits=0
    data.withUnsafeBufferPointer { buf in
        for k in stride(from:0,to:n,by:512) {
            if detector.consume(buf.baseAddress!+k,count:min(512,n-k),stride:1) { hits += 1 }
        }
    }
    var s=totals[label] ?? (0,0)
    s.cases+=1
    if hits==expect {s.ok+=1}
    totals[label]=s
}
for rate in [16000.0,44100,48000,96000] {
    for k in 0..<12 {
        let start=0.27+0.0005*Double(k)
        run("normal",rate,start,1)
        run("quieter",rate,start,1,level:0.034)
        run("muffled",rate,start,1)
        run("spread attack",rate,start,1,level:0.083,rise:0.012)
        run("room echo",rate,start,1,level:0.10,decay:0.085)
        run("noisier room",rate,start,1,level:0.068,background:0.013)
        for label in ["noise","low thump","hum","voiced","steady hiss","impulse"] {
            run(label,rate,start,0)
        }
    }
}
for label in totals.keys.sorted() { print(label,totals[label]!.ok,"/",totals[label]!.cases) }
precondition(totals.values.allSatisfy { $0.ok == $0.cases }, "Clap variant regression")
