import Foundation
import CoreGraphics
import AVFoundation
@testable import PoseGrabCore

enum Fixtures {
    static func measure(quality: Double = 0.7, sharpness: Double = 300, facePixels: Double = 400, size: Double = 0.3,
                        eyes: Double? = 0.3, luma: Double = 0.5, yaw: Double = 0, pitch: Double = 0, roll: Double = 0) -> FaceMeasure {
        var m = FaceMeasure()
        m.quality = quality
        m.sharpness = sharpness
        m.facePixelHeight = facePixels
        m.sizeFraction = size
        m.eyeOpenness = eyes
        m.meanLuma = luma
        m.yaw = yaw
        m.pitch = pitch
        m.roll = roll
        return m
    }

    static func candidate(_ id: Int, time: Double, yaw: Double = 0, pitch: Double = 0, roll: Double = 0,
                          sharpness: Double = 300, quality: Double = 0.7, signature: [Float]? = nil) -> ShotCandidate {
        ShotCandidate(id: id, time: time, measure: measure(quality: quality, sharpness: sharpness, yaw: yaw, pitch: pitch, roll: roll), signature: signature)
    }

    /// Unit vector with energy mostly in one slot, so different `k` are far apart and the same `k` are near.
    static func signature(_ k: Int, jitter: Float = 0, dims: Int = 16) -> [Float] {
        var v = [Float](repeating: 0.05, count: dims)
        v[k % dims] = 1
        v[(k + 1) % dims] += jitter
        return SignatureMath.normalize(v)
    }

    /// Checkerboard with sharp edges (high Laplacian variance).
    static func checker(size: Int, cell: Int = 4) -> GrayImage {
        var p = [UInt8](repeating: 0, count: size * size)
        for y in 0..<size { for x in 0..<size { p[y * size + x] = ((x / cell + y / cell) % 2 == 0) ? 30 : 220 } }
        return GrayImage(width: size, height: size, pixels: p)
    }

    static func boxBlur(_ g: GrayImage, radius: Int) -> GrayImage {
        var out = g.pixels
        let w = g.width, h = g.height
        for y in 0..<h {
            for x in 0..<w {
                var sum = 0, n = 0
                for dy in -radius...radius {
                    for dx in -radius...radius {
                        let xx = x + dx, yy = y + dy
                        if xx >= 0, xx < w, yy >= 0, yy < h { sum += Int(g.pixels[yy * w + xx]); n += 1 }
                    }
                }
                out[y * w + x] = UInt8(sum / n)
            }
        }
        return GrayImage(width: w, height: h, pixels: out)
    }

    static func solidImage(width: Int, height: Int) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.6, green: 0.5, blue: 0.4, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(red: 0.9, green: 0.7, blue: 0.6, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: width / 3, y: height / 2, width: width / 3, height: height / 4))
        return ctx.makeImage()!
    }

    /// A flat-gray H.264 video (no faces).
    static func blankVideo(at url: URL, seconds: Double = 2, fps: Int = 10, width: Int = 160, height: Int = 120) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? NSError(domain: "fixture", code: 1) }
        writer.startSession(atSourceTime: .zero)
        let frames = Int(seconds * Double(fps))
        for i in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
            guard let buffer = pb else { throw NSError(domain: "fixture", code: 2) }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, Int32(100 + i), CVPixelBufferGetBytesPerRow(buffer) * height)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? NSError(domain: "fixture", code: 3) }
    }
}
