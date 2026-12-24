// WallGo（壁纸走起）— 保存到「WallGo」专属相册（照美人图 PhotoAlbumSaver 改名）。
// 建相册需 readWrite 授权；相册不可用时降级存系统相册并明说结果。
import Foundation
import UIKit
import Photos

enum PhotoAlbumSaver {
    enum SaveResult {
        case album        // 已进 WallGo 专属相册
        case libraryOnly  // 降级：只存进系统相册
    }

    enum SaveError: Error {
        case permissionDenied
        case assetCreationFailed
    }

    static let albumTitle = "WallGo"

    static func save(fileURL: URL) async throws -> SaveResult {
        let status = await requestAuthorization()
        guard status == .authorized || status == .limited else {
            AppLog.shared.log("save permission denied status=\(status.rawValue)")
            throw SaveError.permissionDenied
        }
        if let album = try? await fetchOrCreateAlbum(named: albumTitle) {
            do {
                try await addAsset(fileURL: fileURL, to: album)
                AppLog.shared.log("save ok album=\(albumTitle)")
                return .album
            } catch {
                AppLog.shared.log("save to album failed, fallback library: \(error)")
            }
        } else {
            AppLog.shared.log("album unavailable, fallback library")
        }
        try await addAssetToLibrary(fileURL: fileURL)
        AppLog.shared.log("save ok library only")
        return .libraryOnly
    }

    private static func requestAuthorization() async -> PHAuthorizationStatus {
        await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                continuation.resume(returning: status)
            }
        }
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
        throw SaveError.assetCreationFailed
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
        let data = try jpegData(fileURL)
        try await performChanges {
            let creation = PHAssetCreationRequest.forAsset()
            creation.addResource(with: .photo, data: data, options: nil)
            guard let placeholder = creation.placeholderForCreatedAsset,
                  let albumRequest = PHAssetCollectionChangeRequest(for: album) else { return }
            albumRequest.addAssets([placeholder] as NSArray)
        }
    }

    private static func addAssetToLibrary(fileURL: URL) async throws {
        do {
            try await performChanges {
                PHAssetCreationRequest.forAsset()
                    .addResource(with: .photo, fileURL: fileURL, options: nil)
            }
            return
        } catch {
            // 回退 JPEG
        }
        let data = try jpegData(fileURL)
        try await performChanges {
            PHAssetCreationRequest.forAsset()
                .addResource(with: .photo, data: data, options: nil)
        }
    }

    private static func jpegData(_ fileURL: URL) throws -> Data {
        guard let image = UIImage(contentsOfFile: fileURL.path),
              let data = image.jpegData(compressionQuality: 0.95) else {
            throw SaveError.assetCreationFailed
        }
        return data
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
