// 美人图 — 保存到系统相册「美人图」相簿（照搬秀人岛 PhotoAlbumSaver，改相簿名）
import SwiftUI
import UIKit
import Photos

enum PhotoAlbumSaver {
    enum SaveError: Error {
        case permissionDenied
        case albumUnavailable
        case assetCreationFailed
    }

    static let albumTitle = "美人图"

    /// 单张（UIImage）存入「美人图」相簿
    static func save(image: UIImage) async throws {
        let album = try await authorizedAlbum()
        guard let data = image.jpegData(compressionQuality: 0.95) else {
            throw SaveError.assetCreationFailed
        }
        try await performChanges {
            let creation = PHAssetCreationRequest.forAsset()
            creation.addResource(with: .photo, data: data, options: nil)
            guard let placeholder = creation.placeholderForCreatedAsset,
                  let albumRequest = PHAssetCollectionChangeRequest(for: album) else { return }
            albumRequest.addAssets([placeholder] as NSArray)
        }
    }

    /// 单张（本地文件）存入「美人图」相簿
    static func save(fileURL: URL) async throws {
        let album = try await authorizedAlbum()
        try await addAsset(fileURL: fileURL, to: album)
    }

    /// 整套存入「美人图」相簿，返回成功张数（分批写入，单批失败逐张回退）
    static func saveBatch(fileURLs: [URL]) async throws -> Int {
        let album = try await authorizedAlbum()
        var saved = 0
        for chunk in fileURLs.mrtChunked(into: 40) {
            do {
                try await performChanges {
                    var placeholders: [PHObjectPlaceholder] = []
                    for url in chunk {
                        let creation = PHAssetCreationRequest.forAsset()
                        creation.addResource(with: .photo, fileURL: url, options: nil)
                        if let placeholder = creation.placeholderForCreatedAsset {
                            placeholders.append(placeholder)
                        }
                    }
                    if let albumRequest = PHAssetCollectionChangeRequest(for: album),
                       !placeholders.isEmpty {
                        albumRequest.addAssets(placeholders as NSArray)
                    }
                }
                saved += chunk.count
            } catch {
                for url in chunk {
                    if (try? await addAsset(fileURL: url, to: album)) != nil { saved += 1 }
                }
            }
        }
        return saved
    }

    private static func authorizedAlbum() async throws -> PHAssetCollection {
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
        guard status == .authorized || status == .limited else {
            throw SaveError.permissionDenied
        }
        return try await fetchOrCreateAlbum(named: albumTitle)
    }

    private static func fetchOrCreateAlbum(named title: String) async throws -> PHAssetCollection {
        if let existing = fetchAlbum(named: title) { return existing }
        var placeholder: PHObjectPlaceholder?
        try await performChanges {
            placeholder = PHAssetCollectionChangeRequest
                .creationRequestForAssetCollection(withTitle: title)
                .placeholderForCreatedAssetCollection
        }
        if let identifier = placeholder?.localIdentifier,
           let created = PHAssetCollection.fetchAssetCollections(
               withLocalIdentifiers: [identifier], options: nil).firstObject {
            return created
        }
        if let existing = fetchAlbum(named: title) { return existing }
        throw SaveError.albumUnavailable
    }

    private static func fetchAlbum(named title: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", title)
        return PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .albumRegular, options: options).firstObject
    }

    private static func addAsset(fileURL: URL, to album: PHAssetCollection) async throws {
        do {
            try await performChanges {
                let creation = PHAssetCreationRequest.forAsset()
                creation.addResource(with: .photo, fileURL: fileURL, options: nil)
                guard let placeholder = creation.placeholderForCreatedAsset,
                      let albumRequest = PHAssetCollectionChangeRequest(for: album) else { return }
                albumRequest.addAssets([placeholder] as NSArray)
            }
            return
        } catch {
            // Photos 不接受原格式时回退 JPEG 数据
        }
        guard let image = UIImage(contentsOfFile: fileURL.path),
              let data = image.jpegData(compressionQuality: 0.95) else {
            throw SaveError.assetCreationFailed
        }
        try await performChanges {
            let creation = PHAssetCreationRequest.forAsset()
            creation.addResource(with: .photo, data: data, options: nil)
            guard let placeholder = creation.placeholderForCreatedAsset,
                  let albumRequest = PHAssetCollectionChangeRequest(for: album) else { return }
            albumRequest.addAssets([placeholder] as NSArray)
        }
    }

    private static func performChanges(_ changeBlock: @escaping () -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(changeBlock) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? SaveError.assetCreationFailed)
                }
            }
        }
    }
}

extension Array {
    func mrtChunked(into size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}

/// 系统分享（导出到文件等）
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
