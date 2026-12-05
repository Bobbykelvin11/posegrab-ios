import Foundation
import CoreGraphics
import AVFoundation

public struct FaceRecord: Identifiable {
    public let id: Int
    public let frameIndex: Int
    public let time: Double
    public let rect: CGRect
    public let measure: FaceMeasure
    public let signature: [Float]?
    public let thumbnail: CGImage?
    public var personID: Int
}

public struct PersonInfo: Identifiable {
    public let id: Int
    public let count: Int
    public let thumbnail: CGImage?
}

public struct ScanResult {
    public let url: URL
    public let duration: Double
    public let frameSize: CGSize
    public let framesScanned: Int
    public let framesWithFaces: Int
    public var records: [FaceRecord]
    public var persons: [PersonInfo]
}

public enum VideoScanner {
    public static func videoInfo(url: URL) async throws -> (duration: Double, size: CGSize) {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw PoseError.noVideoTrack }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let r = CGRect(origin: .zero, size: natural).applying(transform)
        return (duration.isFinite ? duration : 0, CGSize(width: abs(r.width), height: abs(r.height)))
    }

    /// Exact sample times, `fps` per second.
    public static func sampleTimes(duration: Double, fps: Double) -> [Double] {
        let rate = min(30, max(0.5, fps))
        let count = max(1, Int((duration * rate).rounded(.down)))
        let last = max(0, duration - 0.05)
        return (0..<count).map { min(Double($0) / rate, last) }
    }

    /// Samples frames at exact times (orientation applied), analyzes every face, and groups faces into people.
    public static func scan(url: URL, fps: Double, maxAnalysisSide: CGFloat = 1920, cancel: CancelToken = CancelToken(),
                            progress: @escaping @Sendable (Int, Int) -> Void) async throws -> ScanResult {
        let info = try await videoInfo(url: url)
        let times = sampleTimes(duration: info.duration, fps: fps)
        return try await Task.detached(priority: .userInitiated) { () throws -> ScanResult in
            let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            gen.appliesPreferredTrackTransform = true
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            gen.maximumSize = CGSize(width: maxAnalysisSide, height: maxAnalysisSide)
            let analyzer = FaceAnalyzer()
            var records: [FaceRecord] = []
            var framesWithFaces = 0
            for (i, t) in times.enumerated() {
                if cancel.isCancelled { throw PoseError.cancelled }
                autoreleasepool {
                    if let img = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) {
                        let faces = analyzer.analyze(frame: img, originalSize: info.size)
                        if !faces.isEmpty { framesWithFaces += 1 }
                        for f in faces {
                            records.append(FaceRecord(id: records.count, frameIndex: i, time: t, rect: f.rect, measure: f.measure,
                                                      signature: f.signature, thumbnail: f.thumbnail, personID: 0))
                        }
                    }
                }
                progress(i + 1, times.count)
            }
            return finish(url: url, info: info, scanned: times.count, framesWithFaces: framesWithFaces, records: records)
        }.value
    }

    static func finish(url: URL, info: (duration: Double, size: CGSize), scanned: Int, framesWithFaces: Int, records: [FaceRecord]) -> ScanResult {
        var recs = records
        let samples = recs.map { FaceSample(time: $0.time, rect: $0.rect, signature: $0.signature) }
        let ids = PersonClusterer().assign(samples)
        for i in recs.indices { recs[i].personID = ids[i] }
        var counts: [Int: Int] = [:]
        for r in recs { counts[r.personID, default: 0] += 1 }
        var persons: [PersonInfo] = []
        for pid in counts.keys.sorted() {
            let best = recs.filter { $0.personID == pid && $0.thumbnail != nil }
                .max { FaceScorer.score($0.measure) < FaceScorer.score($1.measure) }
            persons.append(PersonInfo(id: pid, count: counts[pid] ?? 0, thumbnail: best?.thumbnail))
        }
        return ScanResult(url: url, duration: info.duration, frameSize: info.size, framesScanned: scanned,
                          framesWithFaces: framesWithFaces, records: recs, persons: persons)
    }
}
