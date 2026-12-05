import SwiftUI
import UniformTypeIdentifiers

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var showPicker = false
    @State private var showFiles = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            Group {
                if model.jobs.isEmpty {
                    emptyState
                } else {
                    JobsScreen(showPicker: $showPicker, showFiles: $showFiles)
                }
            }
            .navigationTitle("PoseGrab")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
                if !model.jobs.isEmpty {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button("Clear", role: .destructive) { model.clearAll() }
                    }
                }
            }
            .sheet(isPresented: $showPicker) {
                VideoPicker { results in Task { await model.importPicked(results) } }
                    .ignoresSafeArea()
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { Task { await model.importFiles(urls) } }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .alert("PoseGrab", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.alert ?? "") }
        }
    }

    var emptyState: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "person.crop.rectangle.stack")
                .font(.system(size: 64))
                .foregroundStyle(Color.accentColor)
            Text("Clear selfies from any video")
                .font(.title2.bold())
            Text("Pick a video. PoseGrab finds the sharpest, best-lit frames of the person and saves them as numbered selfies, one for each pose.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
            Button { showPicker = true } label: {
                Label("Pick Video", systemImage: "video.badge.plus")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity, minHeight: 64)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.horizontal, 24)
            if model.importing { ProgressView("Loading video…") }
            Button { showFiles = true } label: { Label("Choose from Files", systemImage: "folder") }
            Spacer()
            Spacer()
        }
        .padding()
    }
}

struct JobsScreen: View {
    @EnvironmentObject var model: AppModel
    @Binding var showPicker: Bool
    @Binding var showFiles: Bool

    var body: some View {
        VStack(spacing: 0) {
            if model.jobs.count > 1 { jobStrip }
            if let job = model.currentJob {
                JobView(job: job, showPicker: $showPicker, showFiles: $showFiles)
                    .id(job.id)
            }
        }
    }

    var jobStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(model.jobs) { job in
                    JobChip(job: job, selected: job.id == model.currentJob?.id)
                        .onTapGesture { model.selectedJobID = job.id }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }
}

struct JobChip: View {
    @ObservedObject var job: VideoJob
    let selected: Bool

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Color(.secondarySystemBackground)
                if let p = job.poster { Image(uiImage: p).resizable().scaledToFill() }
            }
            .frame(width: 34, height: 34)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 0) {
                Text(job.name).font(.caption.bold()).lineLimit(1)
                Text(statusText).font(.caption2).foregroundColor(.secondary)
            }
        }
        .padding(6)
        .frame(maxWidth: 190)
        .background(selected ? Color.accentColor.opacity(0.18) : Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    var statusText: String {
        switch job.status {
        case .queued: return "Waiting"
        case .scanning: return "Scanning \(job.scanDone) of \(job.scanTotal)"
        case .ready: return "\(job.selectedShots.count) shots"
        case .saving: return "Saving \(job.saveDone) of \(job.saveTotal)"
        case .saved: return "Saved"
        case .failed: return "No result"
        }
    }
}

struct JobView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var job: VideoJob
    @Binding var showPicker: Bool
    @Binding var showFiles: Bool
    @State private var share: ShareTarget?

    let columns = [GridItem(.adaptive(minimum: 150), spacing: 10)]

    var body: some View {
        VStack(spacing: 0) {
            content
            bottomBar
        }
        .sheet(item: $share) { ShareSheet(items: $0.urls) }
    }

    @ViewBuilder var content: some View {
        switch job.status {
        case .queued:
            centered { ProgressView("Waiting…") }
        case .scanning:
            centered {
                VStack(spacing: 14) {
                    ProgressView(value: Double(job.scanDone), total: Double(max(1, job.scanTotal)))
                        .padding(.horizontal, 40)
                    Text(job.scanTotal == 0 ? "Reading video…" : "Scanning \(job.scanDone) of \(job.scanTotal) frames")
                        .font(.headline.monospacedDigit())
                    Text("Keep PoseGrab open until it finishes.").font(.caption).foregroundColor(.secondary)
                    Button("Cancel", role: .destructive) { model.cancelScan(job) }
                }
            }
        case .failed(let message):
            centered {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundColor(.orange)
                    Text(message).multilineTextAlignment(.center).padding(.horizontal, 30)
                    HStack {
                        Button("Scan again") { model.rescan(job) }.buttonStyle(.borderedProminent)
                        Button("Remove", role: .destructive) { model.remove(job) }.buttonStyle(.bordered)
                    }
                }
            }
        case .ready, .saving, .saved:
            results
        }
    }

    func centered<V: View>(@ViewBuilder _ v: () -> V) -> some View {
        VStack { Spacer(); v(); Spacer() }.frame(maxWidth: .infinity)
    }

    var results: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if job.people.count > 1 { peopleRow }
                Picker("Output", selection: $model.options.style) {
                    ForEach(OutputStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(job.status == .saving)
                HStack {
                    Text("\(job.selectedShots.count) of \(job.shots.count) selected").font(.headline)
                    Spacer()
                    Menu {
                        Button("Select all") { model.setAll(job, selected: true) }
                        Button("Deselect all") { model.setAll(job, selected: false) }
                        Button("Scan again") { model.rescan(job) }
                        Button { showPicker = true } label: { Label("Add more videos", systemImage: "video.badge.plus") }
                    } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                }
                if job.previewing { ProgressView().controlSize(.small) }
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(job.shots) { shot in
                        ShotCell(job: job, shot: shot)
                            .onTapGesture { model.toggle(job, id: shot.id) }
                    }
                }
                if let m = job.savedMessage, job.status == .saved {
                    Label(m, systemImage: "checkmark.seal.fill").font(.footnote).foregroundColor(.green)
                }
                Text("Tap a photo to deselect it. Numbers follow the order of the selected photos.")
                    .font(.caption).foregroundColor(.secondary)
            }
            .padding()
        }
    }

    var peopleRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Choose person").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(job.people) { p in
                        VStack(spacing: 4) {
                            ZStack {
                                Color(.secondarySystemBackground)
                                if let t = p.thumbnail { Image(decorative: t, scale: 1).resizable().scaledToFill() }
                            }
                            .frame(width: 64, height: 64)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(job.personID == p.id ? Color.accentColor : Color.clear, lineWidth: 3))
                            Text("\(p.count) frames").font(.caption2).foregroundColor(.secondary)
                        }
                        .onTapGesture { model.choosePerson(job, id: p.id) }
                    }
                }
            }
        }
    }

    @ViewBuilder var bottomBar: some View {
        switch job.status {
        case .ready, .saved, .saving:
            VStack(spacing: 10) {
                if job.status == .saving {
                    ProgressView(value: Double(job.saveDone), total: Double(max(1, job.saveTotal)))
                    Text("Saving \(job.saveDone) of \(job.saveTotal)…").font(.headline.monospacedDigit())
                } else {
                    Button { Task { await model.save(job) } } label: {
                        Label("Save All (\(job.selectedShots.count))", systemImage: "square.and.arrow.down")
                            .font(.title3.bold())
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(job.selectedShots.isEmpty || job.previewing && job.shots.allSatisfy { $0.thumb == nil })
                    if model.jobs.filter({ $0.status == .ready }).count > 1 {
                        Button("Save all videos") { Task { await model.saveAll() } }
                    }
                    if job.status == .saved, !job.savedFiles.isEmpty {
                        HStack {
                            Button { share = ShareTarget(urls: job.savedFiles) } label: {
                                Label("Share all", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            Button {
                                if let z = model.zipURL(for: job) { share = ShareTarget(urls: [z]) }
                            } label: { Label("Share zip", systemImage: "doc.zipper").frame(maxWidth: .infinity) }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .padding()
            .background(.bar)
        default:
            EmptyView()
        }
    }
}

struct ShotCell: View {
    @ObservedObject var job: VideoJob
    let shot: ShotItem

    var body: some View {
        let number = job.number(of: shot.id)
        VStack(spacing: 4) {
            ZStack {
                Color(.secondarySystemBackground)
                if let t = shot.thumb {
                    Image(uiImage: t).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .aspectRatio(0.8, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .opacity(shot.selected ? 1 : 0.35)
            .overlay(alignment: .topLeading) {
                if let n = number {
                    Text("\(n)").font(.caption.bold().monospacedDigit()).foregroundColor(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.accentColor, in: Capsule()).padding(6)
                }
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: shot.selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(shot.selected ? Color.white : Color.secondary, shot.selected ? Color.green : Color.clear)
                    .padding(6)
            }
            Text("\(shot.candidate.bin.label) \u{00B7} \(String(format: "%.1f", shot.candidate.time)) s")
                .font(.caption2).foregroundColor(.secondary)
        }
    }
}
