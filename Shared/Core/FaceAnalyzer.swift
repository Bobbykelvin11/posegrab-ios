import Foundation
import CoreGraphics
import Vision

public struct AnalyzedFace {
    /// Vision-style normalized rect (origin bottom-left).
    public let rect: CGRect
    public let measure: FaceMeasure
    public let signature: [Float]?
    public let thumbnail: CGImage?
}

/// Runs Vision on one upright frame: face rectangles, capture quality and landmarks, then scores
/// sharpness, size, eyes and exposure on the face crop.
public final class FaceAnalyzer {
    public var maxFaces = 6
    public init() {}

    public func analyze(frame: CGImage, originalSize: CGSize, wantSignatures: Bool = true) -> [AnalyzedFace] {
        let fw = CGFloat(frame.width), fh = CGFloat(frame.height)
        guard fw > 0, fh > 0 else { return [] }
        let handler = VNImageRequestHandler(cgImage: frame, options: [:])
        let rectReq = VNDetectFaceRectanglesRequest()
        do { try handler.perform([rectReq]) } catch { return [] }
        var faces: [VNFaceObservation] = rectReq.results ?? []
        guard !faces.isEmpty else { return [] }
        faces.sort { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
        if faces.count > maxFaces { faces = Array(faces.prefix(maxFaces)) }

        let lmReq = VNDetectFaceLandmarksRequest()
        lmReq.inputFaceObservations = faces
        let qReq = VNDetectFaceCaptureQualityRequest()
        qReq.inputFaceObservations = faces
        try? handler.perform([lmReq, qReq])
        let lmObs: [VNFaceObservation] = lmReq.results ?? []
        let qObs: [VNFaceObservation] = qReq.results ?? []

        var out: [AnalyzedFace] = []
        let origH = max(1, originalSize.height)
        for f in faces {
            let bb = f.boundingBox
            guard bb.width > 0, bb.height > 0 else { continue }
            let lm = Self.match(lmObs, to: bb) ?? f
            let qo = Self.match(qObs, to: bb)
            var m = FaceMeasure()
            m.quality = Self.dbl(qo?.faceCaptureQuality) ?? Self.dbl(lm.faceCaptureQuality) ?? 0.5
            m.facePixelHeight = Double(bb.height * origH)
            m.sizeFraction = Double(bb.height)
            m.touchesEdge = bb.minX < 0.01 || bb.maxX > 0.99 || bb.minY < 0.01 || bb.maxY > 0.99

            let rad = 180.0 / Double.pi
            var yaw = (Self.dbl(f.yaw) ?? Self.dbl(lm.yaw) ?? 0) * rad
            let pitch = (Self.dbl(f.pitch) ?? Self.dbl(lm.pitch) ?? 0) * rad
            let roll = (Self.dbl(f.roll) ?? Self.dbl(lm.roll) ?? 0) * rad

            let facePx = CGRect(x: bb.minX * fw, y: (1 - bb.maxY) * fh, width: bb.width * fw, height: bb.height * fh)
            if let landmarks = lm.landmarks {
                let size = CGSize(width: fw, height: fh)
                let left = landmarks.leftEye?.pointsInImage(imageSize: size) ?? []
                let right = landmarks.rightEye?.pointsInImage(imageSize: size) ?? []
                let openL = Self.openness(left), openR = Self.openness(right)
                if let a = openL, let b = openR {
                    m.eyeOpenness = abs(yaw) > 35 ? max(a, b) : (a + b) / 2
                } else {
                    m.eyeOpenness = openL ?? openR
                }
                // Fix the sign of yaw from where the nose sits relative to the eyes (toward picture-left = negative).
                let nosePts = landmarks.nose?.pointsInImage(imageSize: size) ?? []
                if !nosePts.isEmpty, !left.isEmpty, !right.isEmpty {
                    let noseX = nosePts.reduce(0) { $0 + $1.x } / CGFloat(nosePts.count)
                    let eyesX = (left + right).reduce(0) { $0 + $1.x } / CGFloat(left.count + right.count)
                    let offset = (noseX - eyesX) / max(1, facePx.width)
                    if abs(offset) > 0.03 { yaw = (offset < 0 ? -1 : 1) * abs(yaw) }
                }
            }
            m.yaw = yaw
            m.pitch = pitch
            m.roll = roll
            m.selfieFit = CropPlanner.selfieFit(face: facePx, imageSize: CGSize(width: fw, height: fh))

            if let crop = Self.crop(frame, facePx, expand: 0.10), let g = ImageMath.gray(from: crop, width: 224, height: 224) {
                m.sharpness = ImageMath.laplacianVariance(g)
                m.meanLuma = ImageMath.meanLuma(g)
                m.clippedFraction = ImageMath.clippedFraction(g)
            } else {
                m.sharpness = 0
            }

            var signature: [Float]?
            if wantSignatures, facePx.height >= 64, let crop = Self.crop(frame, facePx, expand: 0.15) {
                signature = Self.featurePrint(crop)
            }
            var thumb: CGImage?
            if facePx.height >= 48, let crop = Self.crop(frame, facePx, expand: 0.35) {
                thumb = ImageMath.resized(crop, maxSide: 96)
            }
            out.append(AnalyzedFace(rect: bb, measure: m, signature: signature, thumbnail: thumb))
        }
        return out
    }

    /// Reads a number whether Vision exposes it as NSNumber or Float.
    static func dbl(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let f = v as? Float { return Double(f) }
        if let d = v as? Double { return d }
        return nil
    }

    static func match(_ list: [VNFaceObservation], to bb: CGRect) -> VNFaceObservation? {
        var best: VNFaceObservation?
        var bestIOU: CGFloat = 0.3
        for o in list {
            let v = PersonClusterer.iou(o.boundingBox, bb)
            if v >= bestIOU { best = o; bestIOU = v }
        }
        return best
    }

    /// Height / width of the eye outline (about 0.25-0.4 open, under 0.15 closed).
    static func openness(_ pts: [CGPoint]) -> Double? {
        guard pts.count >= 4 else { return nil }
        var minX = CGFloat.infinity, maxX = -CGFloat.infinity, minY = CGFloat.infinity, maxY = -CGFloat.infinity
        for p in pts {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let w = maxX - minX
        guard w > 1 else { return nil }
        return Double((maxY - minY) / w)
    }

    /// Crops a pixel rect (origin top-left) expanded by a fraction on each side, clamped to the image.
    static func crop(_ image: CGImage, _ rect: CGRect, expand: CGFloat) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let r = rect.insetBy(dx: -rect.width * expand, dy: -rect.height * expand).intersection(bounds).integral.intersection(bounds)
        guard !r.isNull, r.width >= 8, r.height >= 8 else { return nil }
        return image.cropping(to: r)
    }

    static func featurePrint(_ crop: CGImage) -> [Float]? {
        let req = VNGenerateImageFeaturePrintRequest()
        req.imageCropAndScaleOption = .scaleFill
        let h = VNImageRequestHandler(cgImage: crop, options: [:])
        do { try h.perform([req]) } catch { return nil }
        guard let obs = req.results?.first, obs.elementType == .float else { return nil }
        let n = obs.data.count / MemoryLayout<Float>.size
        guard n > 0 else { return nil }
        var arr = [Float](repeating: 0, count: n)
        _ = arr.withUnsafeMutableBytes { obs.data.copyBytes(to: $0) }
        return SignatureMath.normalize(arr)
    }
}
