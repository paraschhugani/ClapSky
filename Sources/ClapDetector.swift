enum Sensitivity: Int, CaseIterable {
    case low, balanced, high

    var title: String {
        switch self {
        case .low: "Low"
        case .balanced: "Balanced"
        case .high: "High"
        }
    }

    var minimumPeak: Float {
        switch self {
        case .low: 0.18
        case .balanced: 0.085
        case .high: 0.021
        }
    }
}

struct ClapDetector {
    private let window: Int
    private let minimumPeak: Float
    private let minimumBrightness: Float
    private let highSensitivity: Bool
    private let clapCount: Int

    private var samples = 0
    private var energy: Float = 0
    private var edgeEnergy: Float = 0
    private var peak: Float = 0
    private var previous: Float = 0

    private var frame = 0
    private var ambient: Float = 0.002
    private var previousRMS: Float = 0
    private var earlierRMS: Float = 0
    private var lastLoud = -1_000
    private var attackStart = -1_000
    private var onset: (frame: Int, rms: Float)?
    private var lastClap = -1_000
    private var firstClap: Int?
    private var lastTrigger = -1_000

    init(sampleRate: Double, sensitivity: Sensitivity, clapCount: Int) {
        window = max(1, Int((sampleRate * 0.006).rounded()))
        minimumPeak = sensitivity.minimumPeak
        highSensitivity = sensitivity == .high
        minimumBrightness = (highSensitivity ? 0.235 : 0.38) * Float(min(1.55, max(0.45, 48_000 / sampleRate)))
        self.clapCount = clapCount
    }

    mutating func consume(_ input: UnsafePointer<Float>, count: Int, stride: Int) -> Bool {
        var triggered = false
        for index in 0..<count {
            let sample = input[index * stride]
            let edge = sample - previous
            previous = sample
            energy += sample * sample
            edgeEnergy += edge * edge
            peak = max(peak, abs(sample))
            samples += 1
            if samples == window {
                if finishFrame() { triggered = true }
                energy = 0
                edgeEnergy = 0
                peak = 0
                samples = 0
            }
        }
        return triggered
    }

    private mutating func finishFrame() -> Bool {
        frame += 1
        let rms = (energy / Float(window)).squareRoot()
        // The first few milliseconds of a quiet clap can straddle a frame boundary.
        let before = highSensitivity ? min(earlierRMS, previousRMS) : previousRMS
        earlierRMS = previousRMS
        previousRMS = rms
        if rms > ambient * 2.4 {
            if frame - lastLoud > 9 { attackStart = frame }
            lastLoud = frame
        }

        // Follow the room slowly, without treating a candidate as background.
        if frame <= 24 || (onset == nil && rms < ambient * 3) {
            ambient = max(0.001, ambient * 0.94 + rms * 0.06)
        }

        if var hit = onset {
            // A clap peaks early. A hiss that swells into a vowel should not wake Skydive.
            let age = frame - hit.frame
            if highSensitivity, age > 3, rms > hit.rms * (age >= 10 ? 0.73 : 1.12) {
                onset = nil
                return false
            }
            hit.rms = max(hit.rms, rms)
            if rms <= max(ambient * 1.8, hit.rms * (highSensitivity ? 0.32 : 0.27)) {
                onset = nil
                return registerClap()
            }
            onset = frame - hit.frame < (highSensitivity ? 23 : 16) ? hit : nil
            return false
        }

        // A clap has a fast onset, a broadband edge and a short decay.
        if frame > 24, frame - lastClap >= 23, frame - lastTrigger >= 150,
           (!highSensitivity || frame - attackStart <= 1),
           rms >= max(ambient * (highSensitivity ? 2.8 : 3.6), before * 2.2),
           peak >= max(minimumPeak, rms * 1.55),
           // Reject a lone sample spike when listening for softer claps.
           (!highSensitivity || energy >= 2.5 * peak * peak),
           edgeEnergy >= energy * minimumBrightness * minimumBrightness {
            onset = (frame, rms)
        } else if rms > ambient * 3 {
            // Adapt to persistent background sound even when no clap qualifies.
            ambient += (rms - ambient) * 0.008
        }
        return false
    }

    private mutating func registerClap() -> Bool {
        lastClap = frame
        if clapCount == 2 {
            guard let first = firstClap, frame - first <= 110 else {
                firstClap = frame
                return false
            }
            firstClap = nil
        }
        lastTrigger = frame
        return true
    }
}
