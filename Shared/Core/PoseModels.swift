import Foundation
import CoreGraphics

public enum OutputStyle: String, Codable, CaseIterable, Identifiable {
    case selfie, faceOnly, fullFrame
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .selfie: return "Selfie"
        case .faceOnly: return "Face only"
        case .fullFrame: return "Full frame"
        }
    }
    public var detail: String {
        switch self {
        case .selfie: return "Face and shoulders, 4:5, face centered"
        case .faceOnly: return "Square crop of the face"
        case .fullFrame: return "The whole video frame"
        }
    }
}

public enum ImageFormat: String, Codable, CaseIterable, Identifiable {
    case jpeg, png
    public var id: String { rawValue }
    public var title: String { self == .jpeg ? "JPEG" : "PNG" }
    public var fileExtension: String { self == .jpeg ? "jpg" : "png" }
}

public enum ShotOrder: String, Codable, CaseIterable, Identifiable {
    case time, bestFirst
    public var id: String { rawValue }
    public var title: String { self == .time ? "Time order" : "Best first" }
}

/// Every setting that affects scanning, picking and output.
public struct EngineOptions: Codable, Equatable {
    public var fps: Double = 5
    public var maxPhotos: Int = 20
    public var style: OutputStyle = .selfie
    public var enhance: Bool = true
    public var format: ImageFormat = .jpeg
    public var jpegQuality: Double = 0.95
    public var order: ShotOrder = .time
    public var saveToPhotos: Bool = true
    public var saveToFiles: Bool = true

    public init() {}
}

public enum PoseError: LocalizedError {
    case noVideoTrack, cancelled, noUsableFaces, renderFailed
    public var errorDescription: String? {
        switch self {
        case .noVideoTrack: return "This file has no video track."
        case .cancelled: return "Cancelled."
        case .noUsableFaces: return "No clear, sharp face was found. Try a higher scan rate, or a video where the face is visible and well lit."
        case .renderFailed: return "A photo could not be created from this frame."
        }
    }
}

/// Thread-safe cancel flag.
public final class CancelToken: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    public init() {}
    public func cancel() { lock.lock(); flag = true; lock.unlock() }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}

/// What was measured on one detected face in one frame.
public struct FaceMeasure: Codable, Hashable {
    /// Vision face capture quality, 0...1.
    public var quality: Double = 0.5
    /// Variance of the Laplacian on the face crop (resized to a fixed size). Higher = sharper.
    public var sharpness: Double = 150
    /// Face height in pixels of the original (full resolution) frame.
    public var facePixelHeight: Double = 400
    /// Face height as a fraction of the frame height.
    public var sizeFraction: Double = 0.3
    /// Eye openness (height / width of the eye outline). nil when landmarks were unavailable.
    public var eyeOpenness: Double?
    public var meanLuma: Double = 0.5
    public var clippedFraction: Double = 0
    /// Degrees. Negative yaw = face turned toward the left side of the picture.
    public var yaw: Double = 0
    /// Degrees. Positive = looking up.
    public var pitch: Double = 0
    public var roll: Double = 0
    public var touchesEdge = false
    /// How much of the ideal selfie crop is inside the frame, 0...1.
    public var selfieFit: Double = 1

    public init() {}
}

public enum RejectReason: String, Codable {
    case cutOff, tooSmall, eyesClosed, blurry, lowQuality, badExposure

    public var title: String {
        switch self {
        case .cutOff: return "Face cut off"
        case .tooSmall: return "Face too small"
        case .eyesClosed: return "Eyes closed"
        case .blurry: return "Blurry"
        case .lowQuality: return "Low quality"
        case .badExposure: return "Too dark or too bright"
        }
    }
}

public struct ScoreSettings: Equatable {
    public var minQuality = 0.20
    public var minSharpness = 12.0
    public var minFacePixels = 140.0
    public var minSizeFraction = 0.06
    public var minEyeOpenness = 0.17
    /// Eyes are only judged when the head is turned less than this (degrees).
    public var eyeCheckMaxYaw = 45.0
    public var minLuma = 0.12
    public var maxLuma = 0.93
    public var maxClipped = 0.30
    public init() {}
}

public enum FaceScorer {
    public static func reject(_ m: FaceMeasure, settings s: ScoreSettings = ScoreSettings()) -> RejectReason? {
        if m.touchesEdge { return .cutOff }
        if m.facePixelHeight < s.minFacePixels || m.sizeFraction < s.minSizeFraction { return .tooSmall }
        if let e = m.eyeOpenness, e < s.minEyeOpenness, abs(m.yaw) <= s.eyeCheckMaxYaw { return .eyesClosed }
        if m.sharpness < s.minSharpness { return .blurry }
        if m.quality < s.minQuality { return .lowQuality }
        if m.meanLuma < s.minLuma || m.meanLuma > s.maxLuma || m.clippedFraction > s.maxClipped { return .badExposure }
        return nil
    }

    /// 0...1. Sharpness and Vision quality weigh the most, because the goal is a very clear selfie.
    public static func score(_ m: FaceMeasure, settings: ScoreSettings = ScoreSettings()) -> Double {
        func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
        let quality = clamp(m.quality)
        let sharp = clamp(max(0, m.sharpness) / (max(0, m.sharpness) + 120))
        let size = clamp(m.facePixelHeight / 450)
        let eyes = m.eyeOpenness.map { clamp($0 / 0.30) } ?? 0.8
        let exposure = clamp(1 - abs(m.meanLuma - 0.5) * 1.6) * (1 - min(0.5, m.clippedFraction))
        let base = 0.30 * quality + 0.30 * sharp + 0.15 * size + 0.15 * eyes + 0.10 * exposure
        return base * (0.85 + 0.15 * clamp(m.selfieFit))
    }
}

public enum PoseBin: String, Codable, CaseIterable, Identifiable, Hashable {
    case front, threeQuarterLeft, threeQuarterRight, profileLeft, profileRight, lookingUp, lookingDown, tilt
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .front: return "Front"
        case .threeQuarterLeft: return "Left 3/4"
        case .threeQuarterRight: return "Right 3/4"
        case .profileLeft: return "Left profile"
        case .profileRight: return "Right profile"
        case .lookingUp: return "Looking up"
        case .lookingDown: return "Looking down"
        case .tilt: return "Head tilt"
        }
    }
}

public struct PoseThresholds: Equatable {
    public var profileYaw = 50.0
    public var threeQuarterYaw = 20.0
    public var pitch = 14.0
    public var roll = 14.0
    public init() {}
}

public enum PoseBinner {
    /// Angles in degrees. Yaw below zero = turned toward the left side of the picture.
    public static func bin(yaw: Double, pitch: Double, roll: Double, thresholds t: PoseThresholds = PoseThresholds()) -> PoseBin {
        if abs(yaw) >= t.profileYaw { return yaw < 0 ? .profileLeft : .profileRight }
        if abs(yaw) >= t.threeQuarterYaw { return yaw < 0 ? .threeQuarterLeft : .threeQuarterRight }
        if abs(pitch) >= t.pitch { return pitch > 0 ? .lookingUp : .lookingDown }
        if abs(roll) >= t.roll { return .tilt }
        return .front
    }

    public static func bin(_ m: FaceMeasure, thresholds: PoseThresholds = PoseThresholds()) -> PoseBin {
        bin(yaw: m.yaw, pitch: m.pitch, roll: m.roll, thresholds: thresholds)
    }
}
