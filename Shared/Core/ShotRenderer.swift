import Foundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import AVFoundation
import UniformTypeIdentifiers

/// Pulls exact full-resolution frames (orientation applied) from a video.
public final class FrameSource: @unchecked Sendable {
    private let generator: AVAssetImageGenerator

    public init(url: URL, maxSide: CGFloat? = nil) {
        generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        if let m = maxSide { generator.maximumSize = CGSize(width: m, height: m) }
    }

    public func image(at seconds: Double) throws -> CGImage {
        try generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
    }
}

public enum ShotRenderer {
    static let ciContext = CIContext()

    /// Crops the frame around the face (per style) and optionally applies a light enhancement.
    /// `faceRect` is the Vision-style normalized rect (origin bottom-left).
    public static func render(frame: CGImage, faceRect: CGRect, style: OutputStyle, enhance: Bool, maxSide: Int? = nil) -> CGImage? {
        let size = CGSize(width: frame.width, height: frame.height)
        let facePx = CGRect(x: faceRect.minX * size.width, y: (1 - faceRect.maxY) * size.height,
                            width: faceRect.width * size.width, height: faceRect.height * size.height)
        let crop = CropPlanner.rect(style: style, face: facePx, imageSize: size)
        guard var cg = frame.cropping(to: crop) else { return nil }
        if let m = maxSide, max(cg.width, cg.height) > m { cg = ImageMath.resized(cg, maxSide: m) ?? cg }
        guard enhance else { return cg }
        return enhanceImage(cg) ?? cg
    }

    /// Light enhancement: Apple's auto adjust (tone, color; no red-eye) plus a gentle sharpen.
    public static func enhanceImage(_ cg: CGImage) -> CGImage? {
        let base = CIImage(cgImage: cg)
        var ci = base
        let opts: [CIImageAutoAdjustmentOption: Any] = [.redEye: false]
        for f in ci.autoAdjustmentFilters(options: opts) {
            f.setValue(ci, forKey: kCIInputImageKey)
            if let o = f.outputImage { ci = o }
        }
        let u = CIFilter.unsharpMask()
        u.inputImage = ci
        u.radius = Float(max(1.5, Double(cg.width) / 700))
        u.intensity = 0.6
        if let o = u.outputImage { ci = o }
        return ciContext.createCGImage(ci, from: base.extent)
    }

    public static func encode(_ image: CGImage, format: ImageFormat, quality: Double) -> Data? {
        let out = NSMutableData()
        let type: UTType = format == .png ? .png : .jpeg
        guard let dest = CGImageDestinationCreateWithData(out as CFMutableData, type.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [:]
        if format == .jpeg { props[kCGImageDestinationLossyCompressionQuality] = min(1, max(0.5, quality)) }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest), out.length > 0 else { return nil }
        return out as Data
    }
}

public struct QuickGrabResult {
    public let base: String
    public let files: [URL]
}

public enum PoseEngine {
    public static func mostFrequentPerson(_ result: ScanResult) -> Int? {
        result.persons.max { $0.count < $1.count }?.id
    }

    public static func candidates(from result: ScanResult, person: Int) -> [ShotCandidate] {
        result.records.filter { $0.personID == person }.map {
            ShotCandidate(id: $0.id, time: $0.time, rect: $0.rect, measure: $0.measure, signature: $0.signature)
        }
    }

    /// Best frames for one person, ordered per the options.
    public static func select(result: ScanResult, person: Int, options: EngineOptions) -> [ShotCandidate] {
        var s = SelectionSettings()
        s.maxCount = max(1, options.maxPhotos)
        let picked = ShotSelector.select(candidates(from: result, person: person), selection: s)
        return Numbering.order(picked, by: options.order)
    }

    /// Whole pipeline in one go (used by the share extension): scan, pick the most frequent person,
    /// render numbered files into `outputDir`.
    public static func quickGrab(url: URL, name: String, options: EngineOptions, analysisSide: CGFloat = 1280, outputDir: URL,
                                 progress: @escaping @Sendable (String, Int, Int) -> Void) async throws -> QuickGrabResult {
        let result = try await VideoScanner.scan(url: url, fps: options.fps, maxAnalysisSide: analysisSide) { d, t in
            progress("Scanning", d, t)
        }
        guard let person = mostFrequentPerson(result) else { throw PoseError.noUsableFaces }
        let chosen = select(result: result, person: person, options: options)
        guard !chosen.isEmpty else { throw PoseError.noUsableFaces }
        let base = Numbering.sanitize(name)
        let names = Numbering.fileNames(base: base, count: chosen.count, ext: options.format.fileExtension)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        return try await Task.detached(priority: .userInitiated) { () throws -> QuickGrabResult in
            let source = FrameSource(url: url)
            var files: [URL] = []
            for (i, shot) in chosen.enumerated() {
                try autoreleasepool {
                    let frame = try source.image(at: shot.time)
                    guard let img = ShotRenderer.render(frame: frame, faceRect: shot.rect, style: options.style, enhance: options.enhance),
                          let data = ShotRenderer.encode(img, format: options.format, quality: options.jpegQuality) else { throw PoseError.renderFailed }
                    let dest = outputDir.appendingPathComponent(names[i])
                    try data.write(to: dest, options: .atomic)
                    files.append(dest)
                }
                progress("Saving", i + 1, chosen.count)
            }
            return QuickGrabResult(base: base, files: files)
        }.value
    }
}
