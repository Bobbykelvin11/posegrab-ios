import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

struct ShotItem: Identifiable {
    let candidate: ShotCandidate
    var id: Int { candidate.id }
    var thumb: UIImage?
    var selected = true
}

enum JobStatus: Equatable {
    case queued, scanning, ready, saving, saved, failed(String)
}

@MainActor
final class VideoJob: ObservableObject, Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let cancelToken = CancelToken()
    @Published var status: JobStatus = .queued
    @Published var scanDone = 0
    @Published var scanTotal = 0
    @Published var result: ScanResult?
    @Published var personID: Int?
    @Published var shots: [ShotItem] = []
    @Published var previewing = false
    @Published var saveDone = 0
    @Published var saveTotal = 0
    @Published var savedFiles: [URL] = []
    @Published var savedMessage: String?
    @Published var poster: UIImage?
    var previewToken = UUID()

    init(url: URL, name: String) {
        self.url = url
        self.name = name
    }

    var selectedShots: [ShotItem] { shots.filter { $0.selected } }

    /// Number of a shot among the selected ones (the number its file will get).
    func number(of id: Int) -> Int? {
        var n = 0
        for s in shots where s.selected {
            n += 1
            if s.id == id { return n }
        }
        return nil
    }

    /// People worth showing in the "Choose person" row.
    var people: [PersonInfo] { (result?.persons ?? []).filter { $0.count >= 3 }.prefix(8).map { $0 } }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var options: EngineOptions {
        didSet { optionsChanged(from: oldValue) }
    }
    @Published var jobs: [VideoJob] = []
    @Published var selectedJobID: UUID?
    @Published var alert: String?
    @Published var importing = false
    private var processing = false

    static let optionsKey = "poseOptions"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.optionsKey),
           let o = try? JSONDecoder().decode(EngineOptions.self, from: data) {
            options = o
        } else {
            options = EngineOptions()
        }
    }

    var currentJob: VideoJob? { jobs.first { $0.id == selectedJobID } ?? jobs.first }

    // MARK: Import

    func importPicked(_ results: [PHPickerResult]) async {
        guard !results.isEmpty else { return }
        importing = true
        var failures = 0
        var added: [(URL, String)] = []
        for r in results {
            let provider = r.itemProvider
            do {
                let url = try await Self.loadVideo(provider)
                added.append((url, provider.suggestedName ?? url.deletingPathExtension().lastPathComponent))
            } catch {
                failures += 1
            }
        }
        importing = false
        addVideos(added)
        if failures > 0 { alert = "\(failures) video(s) could not be loaded. If they are in iCloud, open them in Photos first so they download." }
    }

    func importFiles(_ urls: [URL]) async {
        importing = true
        var added: [(URL, String)] = []
        for u in urls {
            let scoped = u.startAccessingSecurityScopedResource()
            defer { if scoped { u.stopAccessingSecurityScopedResource() } }
            if let copy = try? Storage.importCopy(of: u) {
                added.append((copy, u.deletingPathExtension().lastPathComponent))
            }
        }
        importing = false
        addVideos(added)
    }

    nonisolated static func loadVideo(_ provider: NSItemProvider) async throws -> URL {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<URL, Error>) in
            _ = provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, error in
                guard let url else {
                    c.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                    return
                }
                do { c.resume(returning: try Storage.importCopy(of: url)) } catch { c.resume(throwing: error) }
            }
        }
    }

    func addVideos(_ items: [(URL, String)]) {
        for (url, name) in items {
            let job = VideoJob(url: url, name: Numbering.sanitize(name))
            jobs.append(job)
            if selectedJobID == nil { selectedJobID = job.id }
            Task { job.poster = await Self.poster(url) }
        }
        Task { await processQueue() }
    }

    static func poster(_ url: URL) async -> UIImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 240, height: 240)
        guard let cg = try? await gen.image(at: .zero).image else { return nil }
        return UIImage(cgImage: cg)
    }

    func remove(_ job: VideoJob) {
        job.cancelToken.cancel()
        jobs.removeAll { $0.id == job.id }
        if selectedJobID == job.id { selectedJobID = jobs.first?.id }
    }

    func clearAll() {
        for j in jobs { j.cancelToken.cancel() }
        jobs = []
        selectedJobID = nil
    }

    // MARK: Scan

    func processQueue() async {
        guard !processing else { return }
        processing = true
        UIApplication.shared.isIdleTimerDisabled = true
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "PoseGrab scan") {
            UIApplication.shared.endBackgroundTask(bg)
            bg = .invalid
        }
        while let job = jobs.first(where: { $0.status == .queued }) {
            await scan(job)
        }
        UIApplication.shared.isIdleTimerDisabled = false
        if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
        processing = false
    }

    func scan(_ job: VideoJob) async {
        job.status = .scanning
        job.scanDone = 0
        job.scanTotal = 0
        job.shots = []
        job.savedMessage = nil
        do {
            let result = try await VideoScanner.scan(url: job.url, fps: options.fps, cancel: job.cancelToken) { done, total in
                Task { @MainActor in
                    job.scanDone = done
                    job.scanTotal = total
                }
            }
            job.result = result
            job.personID = PoseEngine.mostFrequentPerson(result)
            await reselect(job)
        } catch PoseError.cancelled {
            job.status = .failed("Cancelled")
        } catch {
            job.status = .failed(error.localizedDescription)
        }
    }

    func rescan(_ job: VideoJob) {
        guard job.status != .scanning, job.status != .saving else { return }
        job.status = .queued
        Task { await processQueue() }
    }

    func cancelScan(_ job: VideoJob) { job.cancelToken.cancel() }

    // MARK: Pick shots

    func reselect(_ job: VideoJob) async {
        guard let result = job.result, let person = job.personID else {
            job.shots = []
            job.status = .failed(PoseError.noUsableFaces.localizedDescription)
            return
        }
        let chosen = PoseEngine.select(result: result, person: person, options: options)
        job.shots = chosen.map { ShotItem(candidate: $0) }
        if chosen.isEmpty {
            job.status = .failed(PoseError.noUsableFaces.localizedDescription)
            return
        }
        job.status = .ready
        await renderPreviews(job)
    }

    func choosePerson(_ job: VideoJob, id: Int) {
        guard job.personID != id, job.status == .ready || job.status == .saved else { return }
        job.personID = id
        Task { await reselect(job) }
    }

    func renderPreviews(_ job: VideoJob) async {
        let token = UUID()
        job.previewToken = token
        job.previewing = true
        let items = job.shots.map { ($0.id, $0.candidate.time, $0.candidate.rect) }
        let style = options.style
        let enhance = options.enhance
        let source = FrameSource(url: job.url, maxSide: 1600)
        for (id, time, rect) in items {
            if job.previewToken != token { return }
            let image: UIImage? = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                autoreleasepool { () -> UIImage? in
                    guard let frame = try? source.image(at: time),
                          let cg = ShotRenderer.render(frame: frame, faceRect: rect, style: style, enhance: enhance, maxSide: 700) else { return nil }
                    return UIImage(cgImage: cg)
                }
            }.value
            if job.previewToken != token { return }
            if let i = job.shots.firstIndex(where: { $0.id == id }) { job.shots[i].thumb = image }
        }
        if job.previewToken == token { job.previewing = false }
    }

    func toggle(_ job: VideoJob, id: Int) {
        guard job.status == .ready || job.status == .saved, let i = job.shots.firstIndex(where: { $0.id == id }) else { return }
        job.shots[i].selected.toggle()
        if job.status == .saved { job.status = .ready }
    }

    func setAll(_ job: VideoJob, selected: Bool) {
        for i in job.shots.indices { job.shots[i].selected = selected }
        if job.status == .saved { job.status = .ready }
    }

    private func optionsChanged(from old: EngineOptions) {
        if let data = try? JSONEncoder().encode(options) { UserDefaults.standard.set(data, forKey: Self.optionsKey) }
        guard old != options else { return }
        for job in jobs where job.status == .ready || job.status == .saved {
            if old.maxPhotos != options.maxPhotos {
                Task { await reselect(job) }
            } else if old.order != options.order {
                reorder(job)
            } else if old.style != options.style || old.enhance != options.enhance {
                Task { await renderPreviews(job) }
            }
        }
    }

    private func reorder(_ job: VideoJob) {
        let ordered = Numbering.order(job.shots.map { $0.candidate }, by: options.order)
        var byID: [Int: ShotItem] = [:]
        for s in job.shots { byID[s.id] = s }
        job.shots = ordered.compactMap { byID[$0.id] }
    }

    // MARK: Save

    func saveAll() async {
        for job in jobs where job.status == .ready && !job.selectedShots.isEmpty {
            await save(job)
        }
    }

    func save(_ job: VideoJob) async {
        let chosen = job.selectedShots
        guard !chosen.isEmpty, job.status == .ready || job.status == .saved else { return }
        let o = options
        if o.saveToPhotos, !(await PhotosSaver.requestAddAccess()) {
            alert = "PoseGrab needs permission to add to your Photos. Allow it in Settings > PoseGrab > Photos, or turn off Save to Photos in Settings."
            return
        }
        job.status = .saving
        job.saveDone = 0
        job.saveTotal = chosen.count
        job.savedMessage = nil
        UIApplication.shared.isIdleTimerDisabled = true
        let names = Numbering.fileNames(base: job.name, count: chosen.count, ext: o.format.fileExtension)
        let folder = Storage.uniqueFolder(named: job.name, inFiles: o.saveToFiles)
        let url = job.url
        let shots = chosen.map { ($0.candidate.time, $0.candidate.rect) }
        let source = FrameSource(url: url)
        var files: [URL] = []
        do {
            for (i, shot) in shots.enumerated() {
                let dest = folder.appendingPathComponent(names[i])
                try await Task.detached(priority: .userInitiated) { () throws -> Void in
                    try autoreleasepool {
                        let frame = try source.image(at: shot.0)
                        guard let img = ShotRenderer.render(frame: frame, faceRect: shot.1, style: o.style, enhance: o.enhance),
                              let data = ShotRenderer.encode(img, format: o.format, quality: o.jpegQuality) else { throw PoseError.renderFailed }
                        try data.write(to: dest, options: .atomic)
                    }
                }.value
                files.append(dest)
                job.saveDone = i + 1
            }
            var message = "Saved \(files.count) \(o.style == .selfie ? "selfie" : "photo")\(files.count == 1 ? "" : "s"), numbered \(names.first ?? "") to \(names.last ?? "")."
            if o.saveToPhotos {
                let album = try await PhotosSaver.saveAlbum(title: Numbering.albumTitle(base: job.name), files: files)
                message += album ? " Photos album: \(Numbering.albumTitle(base: job.name))." : " Saved to Photos (the album could not be created)."
            }
            if o.saveToFiles { message += " Files: On My iPhone > PoseGrab > \(folder.lastPathComponent)." }
            job.savedFiles = files
            job.savedMessage = message
            job.status = .saved
        } catch {
            job.status = .ready
            alert = error.localizedDescription
        }
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Builds <video>.zip from the saved photos for sharing.
    func zipURL(for job: VideoJob) -> URL? {
        guard !job.savedFiles.isEmpty else { return nil }
        let dest = Storage.workDir.appendingPathComponent("\(job.name).zip")
        let entries = job.savedFiles.map { (name: $0.lastPathComponent, url: $0) }
        do {
            try ZipWriter.write(files: entries, to: dest)
            return dest
        } catch {
            alert = "The zip file could not be created: \(error.localizedDescription)"
            return nil
        }
    }
}
