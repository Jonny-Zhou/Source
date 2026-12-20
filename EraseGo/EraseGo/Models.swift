import Foundation
import CoreGraphics

/// Editing tools shown in the bottom toolbar (TouchRetouch-style layout).
enum EraseTool: String, CaseIterable, Identifiable {
    case brush        // 画笔涂抹选区
    case smart        // 智能点选
    case lasso        // 套索圈选
    case line         // 线条（电线/栏杆）
    case stamp        // 仿制印章
    case eraser       // 擦除选区
    case quickRepair  // 快速修复（点按即除）

    var id: String { rawValue }

    var title: String {
        switch self {
        case .brush: return "画笔"
        case .smart: return "点选"
        case .lasso: return "套索"
        case .line: return "线条"
        case .stamp: return "印章"
        case .eraser: return "橡皮擦"
        case .quickRepair: return "快修"
        }
    }

    var systemImage: String {
        switch self {
        case .brush: return "paintbrush.pointed"
        case .smart: return "hand.tap"
        case .lasso: return "lasso"
        case .line: return "line.diagonal"
        case .stamp: return "seal"
        case .eraser: return "eraser"
        case .quickRepair: return "bandage"
        }
    }

    /// Tools that paint into the selection mask.
    var paintsMask: Bool {
        switch self {
        case .brush, .lasso, .line, .eraser: return true
        case .smart, .stamp, .quickRepair: return false
        }
    }
}

/// Fill quality tier. AUTO picks by mask size/shape.
enum QualityTier: String, CaseIterable, Identifiable {
    case auto
    case fast
    case high

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "AUTO"
        case .fast: return "快速"
        case .high: return "高质量"
        }
    }
}

/// What a detected candidate represents (drives fill strategy + labels).
enum CandidateKind: String {
    case person   // 人物（连带影子）
    case object   // 背景物体/前景实例
    case text     // 文字

    var title: String {
        switch self {
        case .person: return "人物"
        case .object: return "物体"
        case .text: return "文字"
        }
    }
}

/// A detected, tappable erase candidate (foreground instance or text).
struct EraseCandidate: Identifiable {
    let id = UUID()
    var kind: CandidateKind
    /// Instance index in the Vision observation, nil for text candidates.
    var instanceIndex: Int?
    /// Full-resolution mask (255 = candidate area), same size as the image.
    var mask: [UInt8]
    /// Short label for the chip, e.g. "人物 1".
    var label: String
}

/// Export format choices (TouchRetouch export sheet parity).
enum ExportFormat: String, CaseIterable, Identifiable, Codable {
    case jpeg
    case png
    case heic
    case tiff

    var id: String { rawValue }

    var title: String {
        switch self {
        case .jpeg: return "JPG"
        case .png: return "PNG"
        case .heic: return "HEIC"
        case .tiff: return "TIFF"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .tiff: return "tiff"
        }
    }

    var supportsQuality: Bool { self == .jpeg || self == .heic }
}

/// Export size choices.
enum ExportSize: String, CaseIterable, Identifiable, Codable {
    case small
    case medium
    case original
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .original: return "原始"
        case .custom: return "自定义"
        }
    }

    /// Scale factor for preset sizes (custom uses an explicit width).
    var scale: CGFloat {
        switch self {
        case .small: return 0.25
        case .medium: return 0.5
        case .original, .custom: return 1.0
        }
    }
}

/// Persisted export preferences ("保存当前设置").
struct ExportSettings: Codable {
    var format: ExportFormat = .jpeg
    var quality: Double = 0.95
    var size: ExportSize = .original
    var customWidth: Int = 2000
    var remember: Bool = true

    private static let key = "erasego.exportSettings"

    static func load() -> ExportSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(ExportSettings.self, from: data) else {
            return ExportSettings()
        }
        return decoded
    }

    func save() {
        guard remember, let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }
}

/// A locally stored editing project (recent items / drafts).
struct RecentProject: Identifiable, Codable {
    var id: String
    var createdAt: Date
    var updatedAt: Date
    var assetIdentifier: String?
    var width: Int
    var height: Int
}

/// Entry presets from the home quick actions.
enum QuickAction: String {
    case object     // 消除对象
    case text       // 去文字
    case line       // 去线条
    case quickFix   // 快速修复
}
