import CoreGraphics
import Foundation

/// Isolate faint blue strokes at native scale. Enlarging tiny digits before
/// separating ink can close the loop of a ٥ or drop a fine stroke.
nonisolated enum ReferenceInk {
    static func blueLayer(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= 2400, h <= 1200,
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: 4*w, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var strokes = 0
        for offset in stride(from: 0, to: 4*w*h, by: 4) {
            let contrast = Int(bytes[offset+2]) - Int(bytes[offset])
            let tone = UInt8(clamping: 255 - (contrast - 4)*12)
            if tone < 150 { strokes += 1 }
            bytes[offset] = tone
            bytes[offset+1] = tone
            bytes[offset+2] = tone
        }
        guard strokes >= 20, strokes < w*h/8 else { return nil }
        return context.makeImage()
    }
}
