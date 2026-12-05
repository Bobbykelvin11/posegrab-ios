import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) var dismiss
    @State private var filesSize = 0

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Output", selection: $model.options.style) {
                        ForEach(OutputStyle.allCases) { Text($0.title).tag($0) }
                    }
                    Text(model.options.style.detail).font(.caption).foregroundColor(.secondary)
                    Toggle("Light enhancement (sharpen, auto-adjust)", isOn: $model.options.enhance)
                    Picker("Format", selection: $model.options.format) {
                        ForEach(ImageFormat.allCases) { Text($0.title).tag($0) }
                    }
                    if model.options.format == .jpeg {
                        VStack(alignment: .leading) {
                            Text("JPEG quality: \(Int(model.options.jpegQuality * 100))%")
                            Slider(value: $model.options.jpegQuality, in: 0.7...1, step: 0.01)
                        }
                    }
                } header: { Text("Photos") } footer: {
                    Text("Photos are saved at the video's full resolution.")
                }

                Section {
                    Stepper("Max photos: \(model.options.maxPhotos)", value: $model.options.maxPhotos, in: 1...100)
                    Picker("Numbering order", selection: $model.options.order) {
                        ForEach(ShotOrder.allCases) { Text($0.title).tag($0) }
                    }
                    VStack(alignment: .leading) {
                        Text("Scan rate: \(String(format: "%g", model.options.fps)) frames per second")
                        Slider(value: $model.options.fps, in: 1...15, step: 1)
                    }
                } header: { Text("Picking") } footer: {
                    Text("A higher scan rate finds sharper moments but takes longer. It applies the next time a video is scanned (use Scan again).")
                }

                Section {
                    Toggle("Save to Photos album", isOn: $model.options.saveToPhotos)
                    Toggle("Save to Files", isOn: $model.options.saveToFiles)
                } header: { Text("Where to save") } footer: {
                    Text("Photos: a new album called \"PoseGrab \u{2013} <video name>\". Files: On My iPhone > PoseGrab > <video name>.")
                }

                Section("Storage") {
                    HStack {
                        Text("Copies in Files")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: Int64(filesSize), countStyle: .file)).foregroundColor(.secondary)
                    }
                    Button("Delete copies in Files", role: .destructive) {
                        try? FileManager.default.removeItem(at: Storage.filesRoot)
                        filesSize = Storage.filesFolderSize()
                    }
                    .disabled(filesSize == 0)
                }

                Section("About") {
                    Text("Everything runs on your iPhone with Apple's Vision and AVFoundation. No video leaves your phone and nothing is uploaded.")
                        .font(.footnote)
                    Text("When several people appear, PoseGrab picks the most frequent one. Choose another from the Choose person row.")
                        .font(.footnote).foregroundColor(.secondary)
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "").foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { filesSize = Storage.filesFolderSize() }
        }
    }
}
