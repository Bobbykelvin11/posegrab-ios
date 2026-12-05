import XCTest
import CoreGraphics
@testable import PoseGrabCore

final class ScoringTests: XCTestCase {
    func testLaplacianSharpBeatsBlurAndFlatIsZero() {
        let sharp = Fixtures.checker(size: 64)
        let blurred = Fixtures.boxBlur(sharp, radius: 2)
        let flat = GrayImage(width: 64, height: 64, pixels: [UInt8](repeating: 128, count: 64 * 64))
        let vs = ImageMath.laplacianVariance(sharp), vb = ImageMath.laplacianVariance(blurred), vf = ImageMath.laplacianVariance(flat)
        XCTAssertGreaterThan(vs, vb * 3)
        XCTAssertEqual(vf, 0, accuracy: 0.0001)
    }

    func testLumaAndClipping() {
        let dark = GrayImage(width: 4, height: 4, pixels: [UInt8](repeating: 0, count: 16))
        let bright = GrayImage(width: 4, height: 4, pixels: [UInt8](repeating: 255, count: 16))
        XCTAssertEqual(ImageMath.meanLuma(dark), 0, accuracy: 0.001)
        XCTAssertEqual(ImageMath.meanLuma(bright), 1, accuracy: 0.001)
        XCTAssertEqual(ImageMath.clippedFraction(dark), 1, accuracy: 0.001)
        XCTAssertEqual(ImageMath.clippedFraction(Fixtures.checker(size: 8)), 0, accuracy: 0.001)
    }

    func testGoodFaceIsAccepted() {
        XCTAssertNil(FaceScorer.reject(Fixtures.measure()))
    }

    func testRejectReasons() {
        XCTAssertEqual(FaceScorer.reject(Fixtures.measure(sharpness: 3)), .blurry)
        XCTAssertEqual(FaceScorer.reject(Fixtures.measure(facePixels: 60)), .tooSmall)
        XCTAssertEqual(FaceScorer.reject(Fixtures.measure(size: 0.02)), .tooSmall)
        XCTAssertEqual(FaceScorer.reject(Fixtures.measure(eyes: 0.05)), .eyesClosed)
        XCTAssertEqual(FaceScorer.reject(Fixtures.measure(quality: 0.05)), .lowQuality)
        XCTAssertEqual(FaceScorer.reject(Fixtures.measure(luma: 0.03)), .badExposure)
        XCTAssertEqual(FaceScorer.reject(Fixtures.measure(luma: 0.97)), .badExposure)
        var edge = Fixtures.measure()
        edge.touchesEdge = true
        XCTAssertEqual(FaceScorer.reject(edge), .cutOff)
    }

    func testEyesNotJudgedInProfile() {
        XCTAssertNil(FaceScorer.reject(Fixtures.measure(eyes: 0.05, yaw: 70)))
        XCTAssertNil(FaceScorer.reject(Fixtures.measure(eyes: nil)))
    }

    func testScoreRewardsSharpnessQualityAndEyes() {
        let base = FaceScorer.score(Fixtures.measure())
        XCTAssertGreaterThan(base, FaceScorer.score(Fixtures.measure(sharpness: 40)))
        XCTAssertGreaterThan(base, FaceScorer.score(Fixtures.measure(quality: 0.3)))
        XCTAssertGreaterThan(base, FaceScorer.score(Fixtures.measure(eyes: 0.18)))
        XCTAssertGreaterThan(base, FaceScorer.score(Fixtures.measure(luma: 0.2)))
        XCTAssertGreaterThan(FaceScorer.score(Fixtures.measure(facePixels: 500)), FaceScorer.score(Fixtures.measure(facePixels: 150)))
        XCTAssertTrue((0...1).contains(base))
        var cramped = Fixtures.measure()
        cramped.selfieFit = 0.4
        XCTAssertGreaterThan(base, FaceScorer.score(cramped))
    }
}

final class PoseBinTests: XCTestCase {
    func testBins() {
        XCTAssertEqual(PoseBinner.bin(yaw: 2, pitch: 3, roll: 1), .front)
        XCTAssertEqual(PoseBinner.bin(yaw: -30, pitch: 0, roll: 0), .threeQuarterLeft)
        XCTAssertEqual(PoseBinner.bin(yaw: 30, pitch: 0, roll: 0), .threeQuarterRight)
        XCTAssertEqual(PoseBinner.bin(yaw: -70, pitch: 0, roll: 0), .profileLeft)
        XCTAssertEqual(PoseBinner.bin(yaw: 70, pitch: 0, roll: 0), .profileRight)
        XCTAssertEqual(PoseBinner.bin(yaw: 0, pitch: 20, roll: 0), .lookingUp)
        XCTAssertEqual(PoseBinner.bin(yaw: 0, pitch: -20, roll: 0), .lookingDown)
        XCTAssertEqual(PoseBinner.bin(yaw: 0, pitch: 0, roll: 25), .tilt)
        XCTAssertEqual(PoseBinner.bin(yaw: 0, pitch: 0, roll: -25), .tilt)
    }

    func testBoundaries() {
        XCTAssertEqual(PoseBinner.bin(yaw: 19.9, pitch: 0, roll: 0), .front)
        XCTAssertEqual(PoseBinner.bin(yaw: 20, pitch: 0, roll: 0), .threeQuarterRight)
        XCTAssertEqual(PoseBinner.bin(yaw: 49.9, pitch: 0, roll: 0), .threeQuarterRight)
        XCTAssertEqual(PoseBinner.bin(yaw: 50, pitch: 0, roll: 0), .profileRight)
        XCTAssertEqual(PoseBinner.bin(yaw: 30, pitch: 30, roll: 30), .threeQuarterRight, "yaw wins over pitch and roll")
    }

    func testEveryBinHasALabel() {
        for b in PoseBin.allCases { XCTAssertFalse(b.label.isEmpty) }
    }
}

final class SelectionTests: XCTestCase {
    func testBestPerBinFirst() {
        let c = [
            Fixtures.candidate(1, time: 0, sharpness: 200),
            Fixtures.candidate(2, time: 3, sharpness: 400),
            Fixtures.candidate(3, time: 6, yaw: -30),
            Fixtures.candidate(4, time: 9, yaw: 30),
            Fixtures.candidate(5, time: 12, yaw: 70),
            Fixtures.candidate(6, time: 15, pitch: 25),
        ]
        var s = SelectionSettings()
        s.maxCount = 5
        let picked = ShotSelector.select(c, selection: s)
        XCTAssertEqual(picked.count, 5)
        XCTAssertEqual(Set(picked.map { $0.bin }).count, 5, "one per bin")
        XCTAssertTrue(picked.contains { $0.id == 2 }, "sharper front frame wins the front bin")
        XCTAssertFalse(picked.contains { $0.id == 1 })
    }

    func testMaxCountAndSecondPass() {
        let c = (0..<30).map { Fixtures.candidate($0, time: Double($0)) }
        var s = SelectionSettings()
        s.maxCount = 10
        XCTAssertEqual(ShotSelector.select(c, selection: s).count, 10)
        s.maxCount = 100
        XCTAssertEqual(ShotSelector.select(c, selection: s).count, 30)
    }

    func testMinimumGapBetweenFrames() {
        let c = (0..<20).map { Fixtures.candidate($0, time: Double($0) * 0.2) }
        var s = SelectionSettings()
        s.maxCount = 20
        let picked = ShotSelector.select(c, selection: s).sorted { $0.time < $1.time }
        for i in 1..<picked.count { XCTAssertGreaterThanOrEqual(picked[i].time - picked[i - 1].time, 0.5 - 1e-9) }
        XCTAssertLessThan(picked.count, 20)
    }

    func testNearDuplicatesDropped() {
        let a = Fixtures.signature(2)
        let near = Fixtures.signature(2, jitter: 0.01)
        let far = Fixtures.signature(7)
        let c = [
            Fixtures.candidate(1, time: 0, sharpness: 400, signature: a),
            Fixtures.candidate(2, time: 5, sharpness: 300, signature: near),
            Fixtures.candidate(3, time: 10, sharpness: 200, signature: far),
        ]
        var s = SelectionSettings()
        s.maxCount = 3
        let ids = Set(ShotSelector.select(c, selection: s).map { $0.id })
        XCTAssertEqual(ids, [1, 3])
    }

    func testRejectedAndBlurryFramesNeverPicked() {
        var c = [Fixtures.candidate(1, time: 0, sharpness: 500), Fixtures.candidate(2, time: 3, sharpness: 400)]
        c.append(ShotCandidate(id: 3, time: 6, measure: Fixtures.measure(eyes: 0.02)))
        c.append(Fixtures.candidate(4, time: 9, sharpness: 5))
        c.append(Fixtures.candidate(5, time: 12, sharpness: 100))
        var s = SelectionSettings()
        s.maxCount = 10
        let ids = Set(ShotSelector.select(c, selection: s).map { $0.id })
        XCTAssertEqual(ids, [1, 2], "eyes-closed, blurry and soft (under 40% of the sharp frames) are dropped")
    }

    func testEmptyAndZeroMax() {
        XCTAssertTrue(ShotSelector.select([]).isEmpty)
        var s = SelectionSettings()
        s.maxCount = 0
        XCTAssertTrue(ShotSelector.select([Fixtures.candidate(1, time: 0)], selection: s).isEmpty)
    }

    func testBestFirstIsSortedByScore() {
        let c = (0..<6).map { Fixtures.candidate($0, time: Double($0) * 2, sharpness: Double(100 + $0 * 60)) }
        let picked = ShotSelector.select(c)
        for i in 1..<picked.count { XCTAssertGreaterThanOrEqual(picked[i - 1].score, picked[i].score) }
    }
}

final class NumberingTests: XCTestCase {
    func testFileNamesAreZeroPadded() {
        XCTAssertEqual(Numbering.fileNames(base: "Beach", count: 3, ext: "jpg"), ["Beach_001.jpg", "Beach_002.jpg", "Beach_003.jpg"])
        let many = Numbering.fileNames(base: "V", count: 1200, ext: "png")
        XCTAssertEqual(many.first, "V_0001.png")
        XCTAssertEqual(many.last, "V_1200.png")
        XCTAssertTrue(Numbering.fileNames(base: "V", count: 0, ext: "jpg").isEmpty)
    }

    func testSanitize() {
        XCTAssertEqual(Numbering.sanitize("IMG_1234.MOV"), "IMG_1234")
        XCTAssertEqual(Numbering.sanitize("my/video:one?.mp4"), "my_video_one_")
        XCTAssertEqual(Numbering.sanitize("   "), "Video")
        XCTAssertEqual(Numbering.sanitize(".hidden"), "hidden")
        XCTAssertEqual(Numbering.sanitize("holiday.2024"), "holiday.2024")
        XCTAssertLessThanOrEqual(Numbering.sanitize(String(repeating: "a", count: 200)).count, 60)
    }

    func testOrdering() {
        let shots = [
            Fixtures.candidate(1, time: 9, sharpness: 500),
            Fixtures.candidate(2, time: 1, sharpness: 100),
            Fixtures.candidate(3, time: 5, sharpness: 300),
        ]
        XCTAssertEqual(Numbering.order(shots, by: .time).map { $0.id }, [2, 3, 1])
        XCTAssertEqual(Numbering.order(shots, by: .bestFirst).map { $0.id }, [1, 3, 2])
    }

    func testAlbumTitle() {
        XCTAssertEqual(Numbering.albumTitle(base: "Beach"), "PoseGrab \u{2013} Beach")
    }
}

final class ClusteringTests: XCTestCase {
    func rect(_ x: CGFloat) -> CGRect { CGRect(x: x, y: 0.3, width: 0.2, height: 0.3) }

    func testTrackingKeepsOnePersonAcrossFrames() {
        let samples = (0..<10).map { FaceSample(time: Double($0) * 0.2, rect: rect(0.4 + CGFloat($0) * 0.005), signature: Fixtures.signature($0)) }
        let ids = PersonClusterer().assign(samples)
        XCTAssertEqual(Set(ids).count, 1, "overlapping faces in nearby frames are one person even if feature prints differ")
    }

    func testTwoPeopleAndFrequencyOrder() {
        var samples: [FaceSample] = []
        for i in 0..<12 {
            let t = Double(i) * 0.2
            samples.append(FaceSample(time: t, rect: rect(0.05), signature: Fixtures.signature(3)))
            if i % 3 == 0 { samples.append(FaceSample(time: t, rect: rect(0.7), signature: Fixtures.signature(9))) }
        }
        let ids = PersonClusterer().assign(samples)
        XCTAssertEqual(Set(ids), [0, 1])
        let left = samples.indices.filter { samples[$0].rect.minX < 0.3 }
        XCTAssertTrue(left.allSatisfy { ids[$0] == 0 }, "most frequent person is id 0")
        let right = samples.indices.filter { samples[$0].rect.minX > 0.5 }
        XCTAssertTrue(right.allSatisfy { ids[$0] == 1 })
    }

    func testReturningPersonMatchesByFeaturePrint() {
        var samples: [FaceSample] = []
        for i in 0..<5 { samples.append(FaceSample(time: Double(i) * 0.2, rect: rect(0.1), signature: Fixtures.signature(4))) }
        for i in 0..<3 { samples.append(FaceSample(time: 10 + Double(i) * 0.2, rect: rect(0.6), signature: Fixtures.signature(9))) }
        for i in 0..<5 { samples.append(FaceSample(time: 20 + Double(i) * 0.2, rect: rect(0.5), signature: Fixtures.signature(4, jitter: 0.02))) }
        let ids = PersonClusterer().assign(samples)
        XCTAssertEqual(ids[0], ids[8], "same feature print after a long gap is the same person")
        XCTAssertNotEqual(ids[0], ids[5])
        XCTAssertEqual(Set(ids).count, 2)
    }

    func testSameFrameFacesAreDifferentPeople() {
        let samples = [FaceSample(time: 0, rect: rect(0.1)), FaceSample(time: 0, rect: rect(0.12))]
        let ids = PersonClusterer().assign(samples)
        XCTAssertNotEqual(ids[0], ids[1])
    }
}

final class CropTests: XCTestCase {
    let image = CGSize(width: 1080, height: 1920)
    let face = CGRect(x: 400, y: 600, width: 280, height: 340)

    func testSelfieIsFourByFiveInsideAndCentered() {
        let r = CropPlanner.rect(style: .selfie, face: face, imageSize: image)
        XCTAssertEqual(r.width / r.height, 0.8, accuracy: 0.001)
        XCTAssertTrue(CGRect(origin: .zero, size: image).contains(r))
        XCTAssertEqual(r.midX, face.midX, accuracy: 3)
        XCTAssertEqual((face.midY - r.minY) / r.height, CropPlanner.selfieFaceCenterY, accuracy: 0.01)
        XCTAssertGreaterThan(r.width, face.width * 2)
    }

    func testSelfieShrinksToFitSmallFrame() {
        let big = CGRect(x: 100, y: 100, width: 600, height: 700)
        let r = CropPlanner.rect(style: .selfie, face: big, imageSize: CGSize(width: 800, height: 900))
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 800, height: 900).contains(r))
        XCTAssertEqual(r.width / r.height, 0.8, accuracy: 0.001)
    }

    func testFaceNearEdgeIsClampedInside() {
        let edge = CGRect(x: 20, y: 40, width: 200, height: 240)
        let r = CropPlanner.rect(style: .selfie, face: edge, imageSize: image)
        XCTAssertGreaterThanOrEqual(r.minX, 0)
        XCTAssertGreaterThanOrEqual(r.minY, 0)
        XCTAssertLessThan(CropPlanner.selfieFit(face: edge, imageSize: image), 1)
        XCTAssertEqual(CropPlanner.selfieFit(face: face, imageSize: image), 1, accuracy: 0.0001)
    }

    func testFaceOnlyIsSquareAndFullFrameIsEverything() {
        let r = CropPlanner.rect(style: .faceOnly, face: face, imageSize: image)
        XCTAssertEqual(r.width, r.height)
        XCTAssertGreaterThan(r.width, face.height)
        XCTAssertEqual(CropPlanner.rect(style: .fullFrame, face: face, imageSize: image), CGRect(origin: .zero, size: image))
    }
}

final class RenderTests: XCTestCase {
    func testSelfieRenderSizeAndEncoding() throws {
        let frame = Fixtures.solidImage(width: 1000, height: 1500)
        let rect = CGRect(x: 0.35, y: 0.5, width: 0.3, height: 0.2)
        for enhance in [false, true] {
            let img = try XCTUnwrap(ShotRenderer.render(frame: frame, faceRect: rect, style: .selfie, enhance: enhance))
            XCTAssertEqual(Double(img.width) / Double(img.height), 0.8, accuracy: 0.002)
            XCTAssertLessThanOrEqual(img.width, 1000)
            let jpg = try XCTUnwrap(ShotRenderer.encode(img, format: .jpeg, quality: 0.9))
            XCTAssertEqual(jpg.prefix(2), Data([0xFF, 0xD8]))
            let png = try XCTUnwrap(ShotRenderer.encode(img, format: .png, quality: 1))
            XCTAssertEqual(png.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
        }
    }

    func testMaxSideAndFullFrame() throws {
        let frame = Fixtures.solidImage(width: 800, height: 600)
        let full = try XCTUnwrap(ShotRenderer.render(frame: frame, faceRect: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), style: .fullFrame, enhance: false))
        XCTAssertEqual(full.width, 800)
        let small = try XCTUnwrap(ShotRenderer.render(frame: frame, faceRect: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), style: .fullFrame, enhance: false, maxSide: 200))
        XCTAssertEqual(max(small.width, small.height), 200)
    }
}

final class ZipTests: XCTestCase {
    func testZipIsReadableByUnzip() throws {
        #if os(macOS)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var files: [(name: String, url: URL)] = []
        for i in 1...3 {
            let u = dir.appendingPathComponent("src\(i).bin")
            try Data((0..<(1000 * i)).map { UInt8(($0 + i) % 251) }).write(to: u)
            files.append((name: "Clip_00\(i).jpg", url: u))
        }
        let zip = dir.appendingPathComponent("out.zip")
        try ZipWriter.write(files: files, to: zip)

        func run(_ args: [String]) throws -> (Int32, Data) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            p.arguments = args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, data)
        }
        let test = try run(["-t", zip.path])
        XCTAssertEqual(test.0, 0, String(decoding: test.1, as: UTF8.self))
        for (name, url) in files {
            let r = try run(["-p", zip.path, name])
            XCTAssertEqual(r.1, try Data(contentsOf: url), name)
        }
        #endif
    }

    func testCRC32KnownValue() {
        XCTAssertEqual(ZipWriter.crc32(Array("123456789".utf8)), 0xCBF43926)
    }
}

final class ScanTests: XCTestCase {
    func testSampleTimes() {
        let t = VideoScanner.sampleTimes(duration: 2, fps: 5)
        XCTAssertEqual(t.count, 10)
        XCTAssertEqual(t.first, 0)
        XCTAssertTrue(t.allSatisfy { $0 <= 2 })
        XCTAssertEqual(t[1] - t[0], 0.2, accuracy: 1e-9)
        XCTAssertEqual(VideoScanner.sampleTimes(duration: 0.1, fps: 5).count, 1)
        XCTAssertEqual(VideoScanner.sampleTimes(duration: 10, fps: 15).count, 150)
    }

    func testScanReportsProgressAndFindsNoFacesInBlankVideo() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try await Fixtures.blankVideo(at: url)
        let counter = Counter()
        let result = try await VideoScanner.scan(url: url, fps: 5) { done, total in counter.record(done, total) }
        XCTAssertTrue((9...10).contains(result.framesScanned))
        XCTAssertEqual(counter.last.0, result.framesScanned)
        XCTAssertEqual(counter.last.1, result.framesScanned)
        XCTAssertTrue(result.records.isEmpty)
        XCTAssertEqual(result.frameSize.width, 160)
        XCTAssertNil(PoseEngine.mostFrequentPerson(result))
    }

    func testQuickGrabThrowsWhenNoFaces() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try await Fixtures.blankVideo(at: url, seconds: 1)
        do {
            _ = try await PoseEngine.quickGrab(url: url, name: "Blank", options: EngineOptions(),
                                               outputDir: FileManager.default.temporaryDirectory.appendingPathComponent("qg"), progress: { _, _, _ in })
            XCTFail("expected noUsableFaces")
        } catch PoseError.noUsableFaces {
        }
    }

    func testCancelStopsScan() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        try await Fixtures.blankVideo(at: url)
        let token = CancelToken()
        token.cancel()
        do {
            _ = try await VideoScanner.scan(url: url, fps: 5, cancel: token) { _, _ in }
            XCTFail("expected cancellation")
        } catch PoseError.cancelled {
        }
    }

    func testDefaultOptions() {
        let o = EngineOptions()
        XCTAssertEqual(o.style, .selfie)
        XCTAssertTrue(o.enhance)
        XCTAssertEqual(o.maxPhotos, 20)
        XCTAssertEqual(o.fps, 5)
        XCTAssertEqual(o.format, .jpeg)
        XCTAssertEqual(o.order, .time)
        let data = try? JSONEncoder().encode(o)
        XCTAssertEqual(data.flatMap { try? JSONDecoder().decode(EngineOptions.self, from: $0) }, o)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var d = 0, t = 0
    func record(_ done: Int, _ total: Int) { lock.lock(); d = done; t = total; lock.unlock() }
    var last: (Int, Int) { lock.lock(); defer { lock.unlock() }; return (d, t) }
}
