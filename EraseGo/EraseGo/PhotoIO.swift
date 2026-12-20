import Foundation
import UIKit
import ImageIO
import Photos
import UniformTypeIdentifiers

/// Photo loading/export with EXIF fidelity: the original property
/// dictionary (EXIF/TIFF/GPS/IPTC) is captured at load and written back
/// verbatim on export. Only pixel-dimension fields follow a resize, and
/// orientation is baked into pixels (tag reset to 1) so viewers agree.
enum PhotoIO {

    struct LoadedPhoto {
        /// Orientation-baked working image.
        var pixelImage: PixelImage
        /// Original file bytes (kept for EXIF + project storage).
        var originalData: Data
        /// ImageIO property dictionary of the original.
        var properties: [String: Any]
        /// Photos asset identifier when picked from the library.
        var assetIdentifier: String?
    }

    enum PhotoError: LocalizedError {
        case decodeFailed
        case encodeFailed
        case photosDenied
        case assetMissing
        case saveFailed(String)

        var errorDescription: String? {
            switch self {
            case .decodeFailed: return "无法读取这张照片"
            case .encodeFailed: return "导出编码失败"
            case .photosDenied: return "没有相册权限，请在系统设置中允许 EraseGo 访问照片"
            case .assetMissing: return "找不到原图，无法修改原图"
            case .saveFailed(let message): return "保存失败：\(message)"
            }
        }
    }

    /// Decode photo data, baking orientation, capturing EXIF properties.
    /// Pure ImageIO/CoreGraphics so it is safe to run off the main
    /// thread (full-res decode + un-premultiply used to hitch the UI).
    static func load(data: Data, assetIdentifier: String?) -> LoadedPhoto? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]) ?? [:]
        let pixelWidth = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue ?? 0
        let pixelHeight = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue ?? 0
        let maxPixel = max(pixelWidth, pixelHeight)
        // Full-size thumbnail with transform bakes EXIF orientation.
        var baked: CGImage?
        if maxPixel > 0 {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            baked = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        guard let cg = baked ?? CGImageSourceCreateImageAtIndex(source, 0, nil),
              let pixel = PixelImage(cgImage: cg) else { return nil }
        return LoadedPhoto(pixelImage: pixel, originalData: data,
                           properties: properties, assetIdentifier: assetIdentifier)
    }

    /// Encode with the original EXIF dictionary preserved.
    static func encode(image: PixelImage, format: ExportFormat, quality: Double,
                       size: ExportSize, customWidth: Int,
                       originalProperties: [String: Any]) -> Data? {
        var target = image
        switch size {
        case .small, .medium:
            let nw = max(1, Int(CGFloat(image.width) * size.scale))
            let nh = max(1, Int(CGFloat(image.height) * size.scale))
            target = image.resized(toWidth: nw, height: nh)
        case .custom:
            if customWidth > 0 && customWidth != image.width {
                let nh = max(1, Int(CGFloat(image.height) * CGFloat(customWidth) / CGFloat(image.width)))
                target = image.resized(toWidth: customWidth, height: nh)
            }
        case .original:
            break
        }
        guard let cg = target.makeCGImage() else { return nil }

        var properties = originalProperties
        properties[kCGImagePropertyPixelWidth as String] = target.width
        properties[kCGImagePropertyPixelHeight as String] = target.height
        properties[kCGImagePropertyOrientation as String] = 1
        if var exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            exif[kCGImagePropertyExifPixelXDimension as String] = target.width
            exif[kCGImagePropertyExifPixelYDimension as String] = target.height
            properties[kCGImagePropertyExifDictionary as String] = exif
        }
        if var tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            tiff[kCGImagePropertyTIFFOrientation as String] = 1
            properties[kCGImagePropertyTIFFDictionary as String] = tiff
        }
        if format.supportsQuality {
            properties[kCGImageDestinationLossyCompressionQuality as String] = quality
        }

        let type: UTType
        switch format {
        case .jpeg: type = .jpeg
        case .png: type = .png
        case .heic: type = .heic
        case .tiff: type = .tiff
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cg, properties as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// PNG data for clipboard / previews (EXIF not applicable there).
    static func pngData(image: PixelImage) -> Data? {
        image.makeUIImage()?.pngData()
    }

    // MARK: - Photos destinations

    /// 另存为副本: new asset carrying the encoded data (EXIF intact).
    static func saveAsCopy(data: Data) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw PhotoError.photosDenied }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            } completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoError.saveFailed(error?.localizedDescription ?? "未知错误"))
                }
            }
        }
    }

    /// 修改原图: content-editing output on the source asset (revertible
    /// in Photos). Requires read-write authorization.
    static func modifyOriginal(data: Data, assetIdentifier: String?) async throws {
        guard let assetIdentifier,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetIdentifier], options: nil).firstObject else {
            throw PhotoError.assetMissing
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { throw PhotoError.photosDenied }

        let input: PHContentEditingInput = try await withCheckedThrowingContinuation { continuation in
            let options = PHContentEditingInputRequestOptions()
            options.canHandleAdjustmentData = { _ in true }
            asset.requestContentEditingInput(with: options) { input, _ in
                if let input {
                    continuation.resume(returning: input)
                } else {
                    continuation.resume(throwing: PhotoError.assetMissing)
                }
            }
        }

        let output = PHContentEditingOutput(contentEditingInput: input)
        let adjustment = PHAdjustmentData(
            formatIdentifier: "com.jonny.erasego",
            formatVersion: "1.0",
            data: Data("erasego-edit".utf8))
        output.adjustmentData = adjustment
        do {
            try data.write(to: output.renderedContentURL, options: .atomic)
        } catch {
            throw PhotoError.saveFailed(error.localizedDescription)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges {
                let request = PHAssetChangeRequest(for: asset)
                request.contentEditingOutput = output
            } completionHandler: { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoError.saveFailed(error?.localizedDescription ?? "未知错误"))
                }
            }
        }
    }

    /// Write export data to a temp file for the share sheet （打开方式）.
    static func temporaryFile(data: Data, format: ExportFormat) -> URL? {
        let name = "EraseGo-\(Int(Date().timeIntervalSince1970)).\(format.fileExtension)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - Local project store (recents / drafts)

/// Projects live in Application Support/EraseGo/Projects/<id>/ with the
/// original bytes (EXIF source), the current working PNG, and metadata.
enum ProjectStore {
    private static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("EraseGo/Projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func list() -> [RecentProject] {
        let fm = FileManager.default
        guard let ids = try? fm.contentsOfDirectory(atPath: root.path) else { return [] }
        var projects: [RecentProject] = []
        for id in ids {
            let metaURL = root.appendingPathComponent("\(id)/meta.json")
            if let data = try? Data(contentsOf: metaURL),
               let project = try? JSONDecoder().decode(RecentProject.self, from: data) {
                projects.append(project)
            }
        }
        return projects.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func thumbnailURL(for project: RecentProject) -> URL {
        root.appendingPathComponent("\(project.id)/current.png")
    }

    static func save(id: String, originalData: Data, current: PixelImage,
                     assetIdentifier: String?, createdAt: Date) {
        let dir = root.appendingPathComponent(id, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? originalData.write(to: dir.appendingPathComponent("original.dat"), options: .atomic)
        if let png = PhotoIO.pngData(image: current) {
            try? png.write(to: dir.appendingPathComponent("current.png"), options: .atomic)
        }
        let project = RecentProject(
            id: id, createdAt: createdAt, updatedAt: Date(),
            assetIdentifier: assetIdentifier, width: current.width, height: current.height)
        if let data = try? JSONEncoder().encode(project) {
            try? data.write(to: dir.appendingPathComponent("meta.json"), options: .atomic)
        }
    }

    static func load(id: String) -> (originalData: Data, currentData: Data, project: RecentProject)? {
        let dir = root.appendingPathComponent(id, isDirectory: true)
        guard let original = try? Data(contentsOf: dir.appendingPathComponent("original.dat")),
              let current = try? Data(contentsOf: dir.appendingPathComponent("current.png")),
              let meta = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
              let project = try? JSONDecoder().decode(RecentProject.self, from: meta) else { return nil }
        return (original, current, project)
    }

    static func delete(id: String) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id, isDirectory: true))
    }
}
