import Foundation
import Photos

enum PhotosSaver {
    static func requestAddAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return status == .authorized || status == .limited
    }

    /// Saves the files (already in numbered order) as new photos in a new album, keeping that order.
    /// Falls back to plain saving if the album cannot be created. Returns true when an album was made.
    @discardableResult
    static func saveAlbum(title: String, files: [URL]) async throws -> Bool {
        guard !files.isEmpty else { return false }
        let start = Date().addingTimeInterval(-Double(files.count))
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let albumRequest = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                var placeholders: [PHObjectPlaceholder] = []
                for (i, url) in files.enumerated() {
                    let request = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions()
                    options.originalFilename = url.lastPathComponent
                    request.addResource(with: .photo, fileURL: url, options: options)
                    request.creationDate = start.addingTimeInterval(Double(i))
                    if let p = request.placeholderForCreatedAsset { placeholders.append(p) }
                }
                albumRequest.addAssets(placeholders as NSArray)
            }
            return true
        } catch {
            try await PHPhotoLibrary.shared().performChanges {
                for (i, url) in files.enumerated() {
                    let request = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions()
                    options.originalFilename = url.lastPathComponent
                    request.addResource(with: .photo, fileURL: url, options: options)
                    request.creationDate = start.addingTimeInterval(Double(i))
                }
            }
            return false
        }
    }
}
