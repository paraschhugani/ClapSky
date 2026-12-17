import AppKit
import Vision
import CoreVideo

func panel(text: String, background: NSColor?, ink: NSColor, extra: Bool = false, full: Bool = false,
           font: CGFloat = 17, origin: CGPoint = CGPoint(x: 132, y: 180)) -> CVPixelBuffer {
    let w = 1440, h = 900
    var image: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &image) == kCVReturnSuccess)
    let buffer = image!
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let bits = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer)!, width: w, height: h,
                        bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bits)!
    let frame = CGRect(x: 0, y: 0, width: w, height: h)
    ctx.clear(frame)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: font), .foregroundColor: ink]
    let lines = text.split(separator: "\n").map(String.init)
    let width = lines.map { $0.size(withAttributes: attrs).width }.max() ?? 0
    let rect = CGRect(origin: origin, size: CGSize(width: width + 34, height: CGFloat(lines.count * 24 + 20)))
    if let background {
        background.setFill()
        NSBezierPath(roundedRect: full ? frame : rect, xRadius: 16, yRadius: 16).fill()
    }
    if extra {
        NSColor.white.setFill()
        NSBezierPath(rect: CGRect(x: 450, y: 550, width: 360, height: 86)).fill()
    }
    for (i, line) in lines.enumerated() {
        line.draw(at: CGPoint(x: rect.minX+17, y: rect.maxY-32-24*CGFloat(i)), withAttributes: attrs)
    }
    NSColor.systemBlue.setFill()
    NSBezierPath(ovalIn: CGRect(x: 1124, y: 400, width: 53, height: 43)).fill()
    ctx.flush()
    return buffer
}

let examples: [(String, NSColor?, NSColor)] = [
    ("The blue door is open.", .white, .black),
    ("This is your new reply.", .black, .white),
    ("The notes are ready.\nYour next call starts at noon.", .white, .black),
    ("Hello from your Mac.", nil, .white),
    ("Your calendar is ready.", nil, .black),
    ("Yes", .black, .white),
    ("OK", .white, .black),
    ("Bonjour, je suis ici.", .white, .black),
]
var passed = 0
for (reply, fill, color) in examples {
    let input = panel(text: reply, background: fill, ink: color)
    let crop = ReplyText.crop(input)
    let text = crop.flatMap { ReplyText.recognize($0.image) }
    let expected = reply.replacingOccurrences(of: "\n", with: " ")
    if text == expected { passed += 1 }
    print("Expected \(expected), got \(text ?? "[none]")")
}
print("Recognized \(passed)/\(examples.count) exactly")
precondition(passed == examples.count)
for (extra, full, label) in [(true, false, "multiple panels"), (false, true, "opaque layer"), (false, false, "idle orb")] {
    let input = panel(text: (extra || full) ? "Skip me" : "", background: (extra || full) ? .white : nil, ink: .black, extra: extra, full: full)
    precondition(ReplyText.crop(input) == nil, "Incorrectly included \(label)")
}
var replies = [String]()
let gate = ReplyGate(skipInitial: true) { replies.append($0) }
func wait(_ seconds: Double) {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
}
gate.observe("Old")
wait(0.8)
precondition(replies.isEmpty)
gate.observe(nil)
gate.observe("First")
wait(0.18)
gate.observe("First response")
wait(0.3)
gate.observe("First response")
wait(0.5)
precondition(replies == ["First response"])
gate.observe("First response.")
wait(0.85)
precondition(replies.count == 1)
gate.observe("Reply removed before settling")
gate.observe(nil)
wait(0.8)
precondition(replies.count == 1)
gate.observe("New reply")
wait(0.8)
precondition(replies == ["First response","New reply"])
gate.observe("Paused")
gate.cancel()
wait(0.8)
precondition(replies.count == 2)
print("Blank, opaque and ambiguous overlays, baseline, settling, cancellation and repeat tests passed")
