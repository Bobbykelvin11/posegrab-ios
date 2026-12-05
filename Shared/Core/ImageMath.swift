import Foundation
import CoreGraphics

/// 8-bit grayscale pixels (0...255), row by row.
public struct GrayImage {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width
        self.height = height
        self.pixels = pixels
    }
}

public enum ImageMath {
    /// Variance of the 3x3 Laplacian response. High = sharp, low = blurry.
    public static func laplacianVariance(_ g: GrayImage) -> Double {
        let w = g.width, h = g.height
        guard w >= 3, h >= 3, g.pixels.count >= w * h else { return 0 }
        var sum = 0.0, sumSq = 0.0, n = 0.0
        g.pixels.withUnsafeBufferPointer { p in
            for y in 1..<(h - 1) {
                for x in 1..<(w - 1) {
                    let i = y * w + x
                    let up = Double(p[i - w])
                    let down = Double(p[i + w])
                    let left = Double(p[i - 1])
                    let right = Double(p[i + 1])
                    let center = Double(p[i])
                    let v: Double = up + down + left + right - 4.0 * center
                    sum += v
                    sumSq += v * v
                    n += 1
                }
            }
        }
        guard n > 0 else { return 0 }
        let mean = sum / n
        return max(0, sumSq / n - mean * mean)
    }

    /// Mean brightness, 0...1.
    public static func meanLuma(_ g: GrayImage) -> Double {
        guard !g.pixels.isEmpty else { return 0 }
        var total = 0
        for p in g.pixels { total += Int(p) }
        return Double(total) / (255.0 * Double(g.pixels.count))
    }

    /// Fraction of pixels that are nearly black or nearly white.
    public static func clippedFraction(_ g: GrayImage, low: UInt8 = 5, high: UInt8 = 250) -> Double {
        guard !g.pixels.isEmpty else { return 0 }
        var n = 0
        for p in g.pixels where p <= low || p >= high { n += 1 }
        return Double(n) / Double(g.pixels.count)
    }

    public static func gray(from image: CGImage, width: Int, height: Int) -> GrayImage? {
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        let cs = CGColorSpaceCreateDeviceGray()
        let ok: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? GrayImage(width: width, height: height, pixels: pixels) : nil
    }

    /// Scales down so the long side is `maxSide` (never scales up).
    public static func resized(_ image: CGImage, maxSide: Int) -> CGImage? {
        let w = image.width, h = image.height
        let longSide = max(w, h)
        guard longSide > maxSide, maxSide > 0 else { return image }
        let scale = Double(maxSide) / Double(longSide)
        let nw = max(1, Int((Double(w) * scale).rounded())), nh = max(1, Int((Double(h) * scale).rounded()))
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage()
    }
}

/// Helpers for face feature-print vectors (unit length, so distances are comparable).
public enum SignatureMath {
    public static func normalize(_ v: [Float]) -> [Float] {
        var s: Float = 0
        for x in v { s += x * x }
        let n = s.squareRoot()
        guard n > 0 else { return v }
        return v.map { $0 / n }
    }

    /// Euclidean distance between two unit vectors (0 = identical, up to 2). Infinity if sizes differ.
    public static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var s: Float = 0
        for i in 0..<a.count {
            let d = a[i] - b[i]
            s += d * d
        }
        return s.squareRoot()
    }

    public static func distance(_ a: [Float]?, _ b: [Float]?) -> Float {
        guard let a, let b else { return .infinity }
        return distance(a, b)
    }
}
