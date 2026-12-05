import UIKit
import SwiftUI
import UniformTypeIdentifiers

/// "Grab poses" share-sheet action. Free Apple IDs strip App Groups, so the extension does the whole job
/// itself with default settings: scan the video, pick the most frequent person, save numbered selfies
/// to a new Photos album. Open PoseGrab for people choice, previews, deselecting and all options.
final class ShareViewController: UIViewController {
    private let state = ShareState()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareCard(state: state, close: { [weak self] in self?.done() }))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        Task { @MainActor in await run() }
    }

    private func done() { extensionContext?.completeRequest(returningItems: nil) }

    @MainActor private func run() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.movie.identifier) }) else {
            state.fail("Nothing to grab. Share a video.")
            return
        }
        guard await PhotosSaver.requestAddAccess() else {
            state.fail("Allow PoseGrab to add to Photos in Settings > PoseGrab > Photos, then try again.")
            return
        }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("GrabPoses-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            let (input, name) = try await Self.load(provider, into: tmp)
            var options = EngineOptions()
            options.fps = 3
            options.maxPhotos = 12
            options.saveToFiles = false
            let result = try await PoseEngine.quickGrab(url: input, name: name, options: options, analysisSide: 1280,
                                                        outputDir: tmp.appendingPathComponent("out", isDirectory: true)) { phase, done, total in
                Task { @MainActor in self.state.update(phase: phase, done: done, total: total) }
            }
            state.message = "Adding to Photos…"
            let album = try await PhotosSaver.saveAlbum(title: Numbering.albumTitle(base: result.base), files: result.files)
            state.finish("Saved \(result.files.count) selfies" + (album ? " to the album \(Numbering.albumTitle(base: result.base))." : "."))
        } catch {
            state.fail(error.localizedDescription)
        }
        try? FileManager.default.removeItem(at: tmp)
    }

    static func load(_ p: NSItemProvider, into dir: URL) async throws -> (URL, String) {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<(URL, String), Error>) in
            _ = p.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, error in
                guard let url else { c.resume(throwing: error ?? CocoaError(.fileReadUnknown)); return }
                let dest = dir.appendingPathComponent("input." + (url.pathExtension.isEmpty ? "mov" : url.pathExtension))
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                    c.resume(returning: (dest, p.suggestedName ?? url.deletingPathExtension().lastPathComponent))
                } catch { c.resume(throwing: error) }
            }
        }
    }
}

@MainActor final class ShareState: ObservableObject {
    @Published var phase = "Starting"
    @Published var done = 0
    @Published var total = 0
    @Published var message = "Looking for clear faces…"
    @Published var finished = false
    @Published var failed = false

    func update(phase: String, done: Int, total: Int) {
        self.phase = phase
        self.done = done
        self.total = total
        message = "\(phase) \(done) of \(total)"
    }
    func finish(_ m: String) { message = m; finished = true }
    func fail(_ m: String) { message = m; finished = true; failed = true }
}

struct ShareCard: View {
    @ObservedObject var state: ShareState
    let close: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer()
                Image(systemName: state.failed ? "exclamationmark.triangle.fill" : (state.finished ? "checkmark.seal.fill" : "person.crop.rectangle.stack"))
                    .font(.system(size: 54))
                    .foregroundColor(state.failed ? .orange : (state.finished ? .green : .accentColor))
                if state.total > 0 && !state.finished {
                    ProgressView(value: Double(state.done), total: Double(state.total)).padding(.horizontal, 40)
                }
                Text(state.message).multilineTextAlignment(.center).padding(.horizontal)
                if !state.finished {
                    Text("Keep this window open. Long videos are faster in the PoseGrab app.")
                        .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                }
                Spacer()
            }
            .navigationTitle("Grab poses")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(state.finished ? "Done" : "Close", action: close) }
            }
        }
    }
}
