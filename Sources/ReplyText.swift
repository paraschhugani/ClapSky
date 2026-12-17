import CoreVideo
import Vision

// The reply is rendered on a transparent drawing layer. Find text or a solid
// bubble without sending an entire display-sized buffer through Vision.
enum ReplyText {
    struct Crop {
        let fingerprint: Int
        let image: CGImage
    }

    static func crop(_ buffer: CVPixelBuffer) -> Crop? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard let box = replyBounds(base.assumingMemoryBound(to: UInt8.self), width, height, rowBytes) else {
            return nil
        }

        let w = Int(box.width), h = Int(box.height)
        let bits = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bits),
              let pixels = context.data else { return nil }
        var hash = Hasher()
        hash.combine(w)
        for y in 0..<h {
            let start = base.advanced(by: (Int(box.minY) + y) * rowBytes + Int(box.minX) * 4)
            pixels.advanced(by: y * w * 4).copyMemory(from: start, byteCount: w * 4)
            hash.combine(bytes: UnsafeRawBufferPointer(start: start, count: w * 4))
        }
        guard let image = context.makeImage() else { return nil }
        return Crop(fingerprint: hash.finalize(), image: image)
    }

    // Streams are configured at one pixel per point. Group nearby ink in
    // 12-point tiles, allowing spaces between words and gaps between lines.
    private static func replyBounds(_ pixels: UnsafePointer<UInt8>, _ width: Int,
                                    _ height: Int, _ rowBytes: Int) -> CGRect? {
        let tile = 12
        let columns = (width + tile - 1) / tile
        let rows = (height + tile - 1) / tile
        var ink = [UInt8](repeating: 0, count: columns * rows)
        var count = 0
        for y in stride(from: 0, to: height, by: 2) {
            let row = pixels.advanced(by: y * rowBytes)
            let offset = (y / tile) * columns
            for x in stride(from: 0, to: width, by: 2) where row[x * 4 + 3] > 26 {
                ink[offset + x / tile] += 1
                count += 1
            }
            if count > width * height / 9 { return nil }
        }
        guard count > 12 else { return nil }

        var candidate: CGRect?
        var compact: [CGRect] = []
        for index in ink.indices where ink[index] > 0 {
            var stack = [index]
            var samples = Int(ink[index])
            ink[index] = 0
            var bounds = CGRect.null
            while let current = stack.popLast() {
                let x = current % columns
                let y = current / columns
                bounds = bounds.union(CGRect(x: x * tile, y: y * tile, width: tile, height: tile))
                for r in max(0, y - 1)...min(rows - 1, y + 1) {
                    for c in max(0, x - 1)...min(columns - 1, x + 1) {
                        let neighbor = r * columns + c
                        if ink[neighbor] == 0 { continue }
                        samples += Int(ink[neighbor])
                        ink[neighbor] = 0
                        stack.append(neighbor)
                    }
                }
            }
            // Exclude pointer dots, the idle orb, and sparse line drawings.
            guard bounds.width >= 36, bounds.height >= 12, samples >= 18 else { continue }
            if bounds.width <= 72, bounds.height <= 72, samples > 260 {
                compact.append(bounds)
                continue
            }
            let area = bounds.width * bounds.height
            guard CGFloat(samples * 4) > area * 0.035 else { continue }
            guard candidate == nil, area <= 1_200_000, bounds.height < CGFloat(height) * 0.9 else {
                return nil
            }
            candidate = bounds
        }
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        if candidate == nil {
            // A short answer like “OK” is the size of a control. Look for
            // contrasting strokes inside it, ignoring the transparent rim.
            for box in compact {
                let clipped = box.intersection(frame)
                guard clipped.width > 12, clipped.height > 12 else { continue }
                let inset = clipped.insetBy(dx: 6, dy: 6)
                var low = 255, high = 0
                for y in Int(inset.minY)..<Int(inset.maxY) {
                    let row = pixels.advanced(by: y * rowBytes)
                    for x in Int(inset.minX)..<Int(inset.maxX) where row[4 * x + 3] > 180 {
                        let green = Int(row[4 * x + 1]) * 255 / Int(row[4 * x + 3])
                        low = min(low, green)
                        high = max(high, green)
                    }
                }
                if high - low > 70 {
                    guard candidate == nil else { return nil }
                    candidate = box
                }
            }
        }
        return candidate?.insetBy(dx: -5, dy: -5).intersection(frame)
    }

    static func recognize(_ image: CGImage) -> String? {
        // Enlarge only the small crop so that a one-point stroke is legible.
        let factor = image.width * image.height < 400_000 ? 2 : 1
        let w = image.width * factor, h = image.height * factor
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        context.setFillColor(gray: 0.54, alpha: 1)
        context.fill(rect)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        guard let prepared = context.makeImage() else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        request.minimumTextHeight = min(0.05, Float(7) / Float(image.height))
        let handler = VNImageRequestHandler(cgImage: prepared, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first }
            .filter { $0.confidence >= 0.3 }.map(\.string)
        let text = lines.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard text.utf8.count <= 12_000, text.contains(where: \.isNumber) || text.filter(\.isLetter).count >= 2 else {
            return nil
        }
        return text
    }
}
