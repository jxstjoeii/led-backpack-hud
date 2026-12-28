import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An animation cut down to what the panel can store: 64x64 and at most
/// 48 frames. More frames would make the upload take minutes.
struct PanelClip {
    static let maxFrames = 48

    let gif: Data
    let images: [CGImage]
    private let ends: [TimeInterval]

    /// Takes any GIF or picture. Fills the square and crops what sticks out.
    static func make(from data: Data) -> PanelClip? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }
        let step = max(1, Int((Double(count) / Double(maxFrames)).rounded(.up)))
        var frames: [(image: CGImage, delay: TimeInterval)] = []
        for index in 0..<count {
            let pause = delay(source, index)
            // A skipped frame's time goes to the one before it, so speed stays right.
            if index % step != 0 {
                if !frames.isEmpty { frames[frames.count - 1].delay += pause }
                continue
            }
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil),
                  let small = shrink(image) else { continue }
            frames.append((small, pause))
        }
        guard !frames.isEmpty else { return nil }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.gif.identifier as CFString, frames.count, nil) else { return nil }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ] as CFDictionary)
        for frame in frames {
            CGImageDestinationAddImage(destination, frame.image, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: frame.delay],
            ] as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { return nil }
        var total: TimeInterval = 0
        let ends = frames.map { frame -> TimeInterval in
            total += frame.delay
            return total
        }
        return PanelClip(gif: output as Data, images: frames.map(\.image), ends: ends)
    }

    func image(at time: TimeInterval) -> CGImage {
        let position = time.truncatingRemainder(dividingBy: ends[ends.count - 1])
        return images[ends.firstIndex { position < $0 } ?? 0]
    }

    private static func delay(_ source: CGImageSource, _ index: Int) -> TimeInterval {
        let all = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = all?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        let seconds = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
            ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
        return seconds < 0.02 ? 0.1 : seconds
    }

    private static func shrink(_ image: CGImage) -> CGImage? {
        let side = Frame.size
        guard image.width > 0, image.height > 0,
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        // Pixel art that is already the right size stays sharp.
        context.interpolationQuality = image.width == side && image.height == side ? .none : .high
        let scale = Double(side) / Double(min(image.width, image.height))
        let width = Double(image.width) * scale
        let height = Double(image.height) * scale
        context.draw(image, in: CGRect(x: (Double(side) - width) / 2, y: (Double(side) - height) / 2,
                                       width: width, height: height))
        return context.makeImage()
    }
}
