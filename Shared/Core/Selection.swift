import Foundation
import CoreGraphics

/// One face in one frame, scored and binned, ready for picking.
public struct ShotCandidate: Identifiable, Hashable {
    public let id: Int
    public let time: Double
    /// Vision-style normalized rect (origin bottom-left) of the face in the oriented frame.
    public let rect: CGRect
    public let measure: FaceMeasure
    public let signature: [Float]?
    public let score: Double
    public let bin: PoseBin

    public init(id: Int, time: Double, rect: CGRect = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4), measure: FaceMeasure,
                signature: [Float]? = nil, scorer: ScoreSettings = ScoreSettings(), thresholds: PoseThresholds = PoseThresholds()) {
        self.id = id
        self.time = time
        self.rect = rect
        self.measure = measure
        self.signature = signature
        self.score = FaceScorer.score(measure, settings: scorer)
        self.bin = PoseBinner.bin(measure, thresholds: thresholds)
    }
}

public struct SelectionSettings: Equatable {
    public var maxCount = 20
    /// Minimum seconds between two picked frames.
    public var minGap = 0.5
    /// Feature-print distance below which two frames count as near-duplicates.
    public var dedupDistance: Float = 0.30
    /// Frames sharper than this fraction of the video's 90th-percentile sharpness only.
    public var relativeSharpness = 0.4
    public init() {}
}

public enum ShotSelector {
    /// Drops rejected frames and frames much softer than the video's sharp ones.
    public static func eligible(_ candidates: [ShotCandidate], scorer: ScoreSettings = ScoreSettings(), relativeSharpness: Double = 0.4) -> [ShotCandidate] {
        let ok = candidates.filter { FaceScorer.reject($0.measure, settings: scorer) == nil }
        guard !ok.isEmpty else { return [] }
        let sorted = ok.map { $0.measure.sharpness }.sorted()
        let p90 = sorted[Int(Double(sorted.count - 1) * 0.9)]
        let floor = p90 * relativeSharpness
        let sharp = ok.filter { $0.measure.sharpness >= floor }
        return sharp.isEmpty ? ok : sharp
    }

    /// Picks the best frame per pose bin, then keeps cycling through the bins for more,
    /// skipping frames that are too close in time or near-duplicates. Returns best-first.
    public static func select(_ candidates: [ShotCandidate], selection: SelectionSettings = SelectionSettings(),
                              scorer: ScoreSettings = ScoreSettings()) -> [ShotCandidate] {
        guard selection.maxCount > 0 else { return [] }
        let pool = eligible(candidates, scorer: scorer, relativeSharpness: selection.relativeSharpness)
        guard !pool.isEmpty else { return [] }

        var byBin: [PoseBin: [ShotCandidate]] = [:]
        for (bin, list) in Dictionary(grouping: pool, by: { $0.bin }) {
            byBin[bin] = list.sorted { $0.score > $1.score }
        }
        var active = byBin.keys.sorted { a, b in
            let sa = byBin[a]![0].score, sb = byBin[b]![0].score
            return sa == sb ? a.rawValue < b.rawValue : sa > sb
        }
        var chosen: [ShotCandidate] = []

        func conflicts(_ c: ShotCandidate) -> Bool {
            for p in chosen {
                if abs(p.time - c.time) < selection.minGap { return true }
                if SignatureMath.distance(p.signature, c.signature) < selection.dedupDistance { return true }
            }
            return false
        }

        while chosen.count < selection.maxCount && !active.isEmpty {
            for bin in active {
                if chosen.count >= selection.maxCount { break }
                var list = byBin[bin] ?? []
                while !list.isEmpty {
                    let first = list.removeFirst()
                    if !conflicts(first) {
                        chosen.append(first)
                        break
                    }
                }
                byBin[bin] = list
            }
            active = active.filter { !(byBin[$0] ?? []).isEmpty }
        }
        return chosen.sorted { $0.score > $1.score }
    }
}

public enum Numbering {
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v", "hevc", "avi", "mkv", "3gp", "mts"]

    /// Safe file/folder name from a video's name (extension removed, no path characters).
    public static func sanitize(_ name: String) -> String {
        var n = name
        let ext = (n as NSString).pathExtension.lowercased()
        if videoExtensions.contains(ext) { n = (n as NSString).deletingPathExtension }
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        var s = n.components(separatedBy: bad).joined(separator: "_").trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst() }
        if s.count > 60 { s = String(s.prefix(60)).trimmingCharacters(in: .whitespaces) }
        return s.isEmpty ? "Video" : s
    }

    public static func order(_ shots: [ShotCandidate], by order: ShotOrder) -> [ShotCandidate] {
        switch order {
        case .time: return shots.sorted { $0.time < $1.time }
        case .bestFirst: return shots.sorted { $0.score == $1.score ? $0.time < $1.time : $0.score > $1.score }
        }
    }

    /// <Base>_001.jpg, <Base>_002.jpg ... (3 digits, more when there are 1000+).
    public static func fileNames(base: String, count: Int, ext: String) -> [String] {
        guard count > 0 else { return [] }
        let width = max(3, String(count).count)
        return (1...count).map { i in
            let n = String(i)
            return "\(base)_\(String(repeating: "0", count: max(0, width - n.count)))\(n).\(ext)"
        }
    }

    public static func albumTitle(base: String) -> String { "PoseGrab \u{2013} \(base)" }
}

public struct FaceSample {
    public var time: Double
    public var rect: CGRect
    public var signature: [Float]?
    public init(time: Double, rect: CGRect, signature: [Float]? = nil) {
        self.time = time
        self.rect = rect
        self.signature = signature
    }
}

/// Groups faces into people. Faces that overlap the same spot within about a second are the same
/// person (tracking); otherwise the face feature print is compared with the people seen so far.
public struct PersonClusterer {
    public var minIOU: CGFloat = 0.25
    public var maxGap = 1.2
    public var matchDistance: Float = 0.5
    public var maxReps = 8
    public init() {}

    struct Track {
        var id: Int
        var rect: CGRect
        var time: Double
    }

    /// Samples must be in time order (faces of one frame next to each other). Person ids are
    /// numbered by how often the person appears (0 = most frequent).
    public func assign(_ samples: [FaceSample]) -> [Int] {
        var ids = [Int](repeating: -1, count: samples.count)
        var tracks: [Track] = []
        var reps: [Int: [[Float]]] = [:]
        var nextID = 0
        var used = Set<Int>()
        var curTime = -Double.infinity

        for (i, s) in samples.enumerated() {
            if s.time != curTime { curTime = s.time; used = [] }
            var best = -1
            var bestIOU = minIOU
            for (ti, t) in tracks.enumerated() where !used.contains(ti) {
                let gap = s.time - t.time
                guard gap >= 0, gap <= maxGap else { continue }
                let v = Self.iou(t.rect, s.rect)
                if v >= bestIOU { best = ti; bestIOU = v }
            }
            let id: Int
            let trackIndex: Int
            if best >= 0 {
                id = tracks[best].id
                trackIndex = best
            } else {
                var matched = -1
                if let sig = s.signature {
                    var bestD = matchDistance
                    for (pid, list) in reps {
                        for r in list {
                            let d = SignatureMath.distance(r, sig)
                            if d < bestD { bestD = d; matched = pid }
                        }
                    }
                }
                if matched >= 0 {
                    id = matched
                } else {
                    id = nextID
                    nextID += 1
                }
                if let existing = tracks.firstIndex(where: { $0.id == id }), !used.contains(existing) {
                    trackIndex = existing
                } else {
                    tracks.append(Track(id: id, rect: s.rect, time: s.time))
                    trackIndex = tracks.count - 1
                }
            }
            tracks[trackIndex].rect = s.rect
            tracks[trackIndex].time = s.time
            used.insert(trackIndex)
            if let sig = s.signature {
                var list = reps[id] ?? []
                if list.count < maxReps, !list.contains(where: { SignatureMath.distance($0, sig) < 0.1 }) {
                    list.append(sig)
                    reps[id] = list
                }
            }
            ids[i] = id
        }

        var counts: [Int: Int] = [:]
        for id in ids { counts[id, default: 0] += 1 }
        let order = counts.keys.sorted { a, b in
            let ca = counts[a]!, cb = counts[b]!
            return ca == cb ? a < b : ca > cb
        }
        var remap: [Int: Int] = [:]
        for (n, id) in order.enumerated() { remap[id] = n }
        return ids.map { remap[$0] ?? 0 }
    }

    public static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0 }
        let i = inter.width * inter.height
        let u = a.width * a.height + b.width * b.height - i
        return u > 0 ? i / u : 0
    }
}

public enum CropPlanner {
    /// Selfie crops are 4:5 (width : height).
    public static let selfieWidthFactor: CGFloat = 2.2
    /// Face center sits this far down from the top of the selfie crop.
    public static let selfieFaceCenterY: CGFloat = 0.40

    /// The crop we would like, before it is limited to the frame. `face` is in pixels, origin top-left.
    public static func idealSelfieRect(face: CGRect) -> CGRect {
        let w = face.width * selfieWidthFactor
        let h = w * 1.25
        return CGRect(x: face.midX - w / 2, y: face.midY - h * selfieFaceCenterY, width: w, height: h)
    }

    /// Fraction of the ideal selfie crop that lies inside the frame (1 = fully inside).
    public static func selfieFit(face: CGRect, imageSize: CGSize) -> Double {
        let ideal = idealSelfieRect(face: face)
        let inter = ideal.intersection(CGRect(origin: .zero, size: imageSize))
        guard !inter.isNull, ideal.width > 0, ideal.height > 0 else { return 0 }
        return Double((inter.width * inter.height) / (ideal.width * ideal.height))
    }

    /// Final pixel crop (integers, inside the image). `face` is in pixels, origin top-left.
    public static func rect(style: OutputStyle, face: CGRect, imageSize: CGSize) -> CGRect {
        let bounds = CGRect(origin: .zero, size: imageSize)
        switch style {
        case .fullFrame:
            return bounds
        case .selfie:
            let ideal = idealSelfieRect(face: face)
            let s = min(1, bounds.width / ideal.width, bounds.height / ideal.height)
            var w = (ideal.width * s / 4).rounded(.down) * 4
            w = max(4, w)
            let h = w * 5 / 4
            return place(width: w, height: h, centerX: face.midX, centerY: face.midY, fy: selfieFaceCenterY, in: bounds)
        case .faceOnly:
            var side = max(face.width, face.height) * 1.7
            side = min(side, bounds.width, bounds.height).rounded(.down)
            side = max(2, side)
            return place(width: side, height: side, centerX: face.midX, centerY: face.midY, fy: 0.5, in: bounds)
        }
    }

    static func place(width w: CGFloat, height h: CGFloat, centerX: CGFloat, centerY: CGFloat, fy: CGFloat, in b: CGRect) -> CGRect {
        let x = min(max(0, (centerX - w / 2).rounded()), max(0, b.width - w))
        let y = min(max(0, (centerY - h * fy).rounded()), max(0, b.height - h))
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
