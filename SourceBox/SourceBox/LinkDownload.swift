import Compression
import Foundation
import SwiftUI
import UIKit

// MARK: - Link download parsing

/// A user-supplied download link, normalized to a direct IPA URL.
struct ParsedLink: Sendable {
    var url: URL
    /// True when the URL points at an itms-services manifest plist that
    /// still needs resolving to the real IPA URL.
    var isManifest: Bool
    var suggestedName: String
    var guessedVersion: String?
}

enum LinkError: Error {
    case empty
    case invalid
    case unsupportedScheme(String)
    /// The link is a software source, not an IPA (carries the inner URL).
    case looksLikeSource(URL)
    case manifestFailed(String)

    var userMessage: String {
        switch self {
        case .empty:
            return "先粘贴一个下载链接"
        case .invalid:
            return "链接格式不正确，请粘贴 IPA 直链或 altstore:// 安装链接"
        case .unsupportedScheme(let scheme):
            return "不支持 \(scheme):// 链接，请粘贴 http(s) IPA 直链"
        case .looksLikeSource:
            return "这是软件源链接，不是 IPA。请到「软件源」里添加这个源"
        case .manifestFailed(let message):
            return "安装清单解析失败：\(message)"
        }
    }
}

enum LinkDownloadParser {
    /// Parses free-form pasted text into a direct IPA link. Accepts direct
    /// http(s) IPA URLs, altstore:// / sidestore:// install deep links,
    /// sourcebox:// download links, itms-services manifests, GitHub blob
    /// page URLs, and text with the link embedded in surrounding words.
    static func parse(_ raw: String) -> Result<ParsedLink, LinkError> {
        guard let candidate = extractCandidate(raw) else {
            return .failure(raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .empty : .invalid)
        }
        return normalize(candidate, depth: 0)
    }

    /// Pulls the first URL-like token out of pasted text (clipboard content
    /// often wraps the link in words or punctuation).
    private static func extractCandidate(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil {
            return trimmed
        }
        let pattern = "(?i)(https?|altstore|sidestore|sourcebox|itms-services)://[^\\s<>\"'，。；]+"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              let range = Range(match.range, in: trimmed) else {
            return nil
        }
        var token = String(trimmed[range])
        while let last = token.last, ")]}>,.;".contains(last) {
            token.removeLast()
        }
        return token.isEmpty ? nil : token
    }

    private static func normalize(_ raw: String, depth: Int) -> Result<ParsedLink, LinkError> {
        guard depth <= 3, let url = URL(string: raw), let scheme = url.scheme?.lowercased() else {
            return .failure(.invalid)
        }
        switch scheme {
        case "altstore", "sidestore", "sourcebox", "itms-services":
            guard let inner = innerURL(from: url) else {
                return .failure(.invalid)
            }
            if scheme == "itms-services" {
                return .success(ParsedLink(
                    url: inner,
                    isManifest: true,
                    suggestedName: suggestedName(for: inner),
                    guessedVersion: guessedVersion(for: inner)
                ))
            }
            return normalize(inner.absoluteString, depth: depth + 1)
        case "http", "https":
            let direct = githubRawURL(url)
            if direct.pathExtension.lowercased() == "json" {
                return .failure(.looksLikeSource(direct))
            }
            if direct.pathExtension.lowercased() == "plist" {
                return .success(ParsedLink(
                    url: direct,
                    isManifest: true,
                    suggestedName: suggestedName(for: direct),
                    guessedVersion: guessedVersion(for: direct)
                ))
            }
            guard direct.host != nil else { return .failure(.invalid) }
            return .success(ParsedLink(
                url: direct,
                isManifest: false,
                suggestedName: suggestedName(for: direct),
                guessedVersion: guessedVersion(for: direct)
            ))
        default:
            return .failure(.unsupportedScheme(scheme))
        }
    }

    /// Inner URL carried by install deep links (?url=… and friends).
    private static func innerURL(from url: URL) -> URL? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else { return nil }
        for name in ["url", "downloadURL", "downloadUrl", "ipa", "link", "file"] {
            if let value = items.first(where: { $0.name.lowercased() == name.lowercased() })?.value,
               !value.isEmpty, let inner = URL(string: value) {
                return inner
            }
        }
        return nil
    }

    /// GitHub blob/raw page URLs → raw file URLs (same rule as sources).
    private static func githubRawURL(_ url: URL) -> URL {
        guard url.host?.lowercased() == "github.com" else { return url }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 5, parts[2] == "blob" || parts[2] == "raw" else { return url }
        let rest = parts.dropFirst(3).joined(separator: "/")
        return URL(string: "https://raw.githubusercontent.com/\(parts[0])/\(parts[1])/\(rest)") ?? url
    }

    private static func suggestedName(for url: URL) -> String {
        var base = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        if base.lowercased().hasSuffix(".ipa") {
            base = String(base.dropLast(4))
        }
        base = base.replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        let generic: Set<String> = ["", "download", "app", "file", "index", "manifest"]
        if generic.contains(base.lowercased()) || base.allSatisfy({ $0.isNumber }) {
            return url.host ?? "链接下载"
        }
        return String(base.prefix(60))
    }

    private static func guessedVersion(for url: URL) -> String? {
        let name = (url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent)
        guard let regex = try? NSRegularExpression(pattern: "(?i)(?:^|[^0-9])v?(\\d+\\.\\d+(?:\\.\\d+){0,3})"),
              let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: name) else {
            return nil
        }
        return String(name[range])
    }

    /// Stable placeholder bundle ID for a link job (replaced by the real
    /// bundle ID once the downloaded IPA is inspected).
    static func syntheticID(for url: URL) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in url.absoluteString.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }
        return "sb.link." + String(hash, radix: 16)
    }

    /// Resolves an itms-services manifest plist to its IPA URL.
    static func resolveManifest(_ url: URL) async -> Result<URL, LinkError> {
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return .failure(.manifestFailed("服务器无响应"))
            }
            guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let items = plist["items"] as? [[String: Any]],
                  let assets = items.first?["assets"] as? [[String: Any]] else {
                return .failure(.manifestFailed("清单格式不正确"))
            }
            for asset in assets where (asset["kind"] as? String) == "software-package" {
                if let value = asset["url"] as? String, let ipa = URL(string: value) {
                    return .success(ipa)
                }
            }
            return .failure(.manifestFailed("清单里没有安装包地址"))
        } catch {
            return .failure(.manifestFailed(error.localizedDescription))
        }
    }
}

// MARK: - IPA inspection

struct IPAInfo: Sendable {
    var bundleIdentifier: String?
    var name: String?
    var version: String?
    var build: String?
    /// Largest AppIcon PNG from the .app root, when present.
    var iconData: Data?
}

/// Reads Payload/<App>.app/Info.plist out of an IPA (a zip) without
/// unzipping the whole package: central-directory lookup + single-entry
/// inflate. Fail-closed: any structural surprise returns nil and the job
/// keeps its placeholder identity.
enum IPAInspector {
    static func inspect(_ fileURL: URL) -> IPAInfo? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        guard let rawSize = try? handle.seekToEnd() else { return nil }
        let fileSize = Int64(rawSize)
        guard fileSize > 22 else { return nil }
        guard let entries = scanEntries(handle: handle, fileSize: fileSize) else { return nil }
        guard let entry = entries.infoPlist else { return nil }
        guard let data = extract(handle: handle, entry: entry) else { return nil }
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        var info = IPAInfo(
            bundleIdentifier: plist["CFBundleIdentifier"] as? String,
            name: (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String),
            version: plist["CFBundleShortVersionString"] as? String,
            build: plist["CFBundleVersion"] as? String
        )
        if let iconEntry = entries.icon {
            info.iconData = extract(handle: handle, entry: iconEntry)
        }
        return info.bundleIdentifier == nil && info.name == nil ? nil : info
    }

    private struct ZipEntry {
        var method: UInt16
        var compressedSize: Int64
        var uncompressedSize: Int64
        var localHeaderOffset: Int64
    }

    private static func read(_ handle: FileHandle, at offset: Int64, count: Int) -> Data? {
        guard offset >= 0, count >= 0 else { return nil }
        do {
            try handle.seek(toOffset: UInt64(offset))
            return try handle.read(upToCount: count)
        } catch {
            return nil
        }
    }

    private static func u16(_ data: Data, _ offset: Int) -> Int? {
        guard offset + 2 <= data.count else { return nil }
        return Int(data[offset]) | (Int(data[offset + 1]) << 8)
    }

    private static func u32(_ data: Data, _ offset: Int) -> Int64? {
        guard offset + 4 <= data.count else { return nil }
        return Int64(data[offset])
            | (Int64(data[offset + 1]) << 8)
            | (Int64(data[offset + 2]) << 16)
            | (Int64(data[offset + 3]) << 24)
    }

    private struct ScannedEntries {
        var infoPlist: ZipEntry?
        var icon: ZipEntry?
        var androidManifest: ZipEntry?
    }

    private static func scanEntries(handle: FileHandle, fileSize: Int64) -> ScannedEntries? {
        let tailCount = Int(min(fileSize, 65_557))
        guard let tail = read(handle, at: fileSize - Int64(tailCount), count: tailCount) else { return nil }
        var eocdOffset: Int?
        var i = tail.count - 22
        while i >= 0 {
            if u32(tail, i) == 0x0605_4b50 {
                eocdOffset = i
                break
            }
            i -= 1
        }
        guard let eocd = eocdOffset,
              let entryCount = u16(tail, eocd + 10),
              let cdSize = u32(tail, eocd + 12),
              let cdOffset = u32(tail, eocd + 16),
              cdOffset != 0xFFFF_FFFF, cdSize > 0, cdSize <= 64 * 1024 * 1024,
              let directory = read(handle, at: cdOffset, count: Int(cdSize)) else {
            return nil
        }
        var cursor = 0
        var scanned = 0
        var scannedEntries = ScannedEntries()
        while cursor + 46 <= directory.count, scanned < entryCount {
            guard u32(directory, cursor) == 0x0201_4b50,
                  let method = u16(directory, cursor + 10),
                  let compressed = u32(directory, cursor + 20),
                  let uncompressed = u32(directory, cursor + 24),
                  let nameLen = u16(directory, cursor + 28),
                  let extraLen = u16(directory, cursor + 30),
                  let commentLen = u16(directory, cursor + 32),
                  let localOffset = u32(directory, cursor + 42) else {
                return nil
            }
            let nameStart = cursor + 46
            guard nameStart + nameLen <= directory.count else { return nil }
            let name = String(decoding: directory[nameStart..<(nameStart + nameLen)], as: UTF8.self)
            if name == "AndroidManifest.xml" {
                scannedEntries.androidManifest = ZipEntry(
                    method: UInt16(method),
                    compressedSize: compressed,
                    uncompressedSize: uncompressed,
                    localHeaderOffset: localOffset
                )
            }
            let parts = name.split(separator: "/")
            if parts.count == 3, parts[0] == "Payload", parts[1].hasSuffix(".app") {
                let zipEntry = ZipEntry(
                    method: UInt16(method),
                    compressedSize: compressed,
                    uncompressedSize: uncompressed,
                    localHeaderOffset: localOffset
                )
                if parts[2] == "Info.plist" {
                    scannedEntries.infoPlist = zipEntry
                } else if parts[2].hasPrefix("AppIcon"), parts[2].hasSuffix(".png") {
                    // Keep the largest icon rendition.
                    if let current = scannedEntries.icon {
                        if uncompressed > current.uncompressedSize { scannedEntries.icon = zipEntry }
                    } else {
                        scannedEntries.icon = zipEntry
                    }
                }
            }
            cursor = nameStart + nameLen + extraLen + commentLen
            scanned += 1
        }
        return scannedEntries
    }

    private static func extract(handle: FileHandle, entry: ZipEntry) -> Data? {
        guard entry.uncompressedSize > 0, entry.uncompressedSize <= 16 * 1024 * 1024,
              entry.compressedSize > 0, entry.compressedSize <= 16 * 1024 * 1024,
              let header = read(handle, at: entry.localHeaderOffset, count: 30),
              u32(header, 0) == 0x0403_4b50,
              let nameLen = u16(header, 26),
              let extraLen = u16(header, 28) else {
            return nil
        }
        let dataOffset = entry.localHeaderOffset + 30 + Int64(nameLen) + Int64(extraLen)
        guard let compressed = read(handle, at: dataOffset, count: Int(entry.compressedSize)),
              compressed.count == Int(entry.compressedSize) else {
            return nil
        }
        switch entry.method {
        case 0:
            return compressed
        case 8:
            var output = Data(count: Int(entry.uncompressedSize))
            let written = output.withUnsafeMutableBytes { dst -> Int in
                compressed.withUnsafeBytes { src -> Int in
                    compression_decode_buffer(
                        dst.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        Int(entry.uncompressedSize),
                        src.baseAddress!.assumingMemoryBound(to: UInt8.self),
                        compressed.count,
                        nil,
                        COMPRESSION_ZLIB
                    )
                }
            }
            guard written == Int(entry.uncompressedSize) else { return nil }
            return output
        default:
            return nil
        }
    }

    /// The AndroidManifest.xml bytes of an APK, for
    /// APKInspector (1.0.59): the same central-directory
    /// scan and single-entry extract.
    static func androidManifestData(handle: FileHandle, fileSize: Int64) -> Data? {
        guard let entry = scanEntries(handle: handle, fileSize: fileSize)?.androidManifest else {
            return nil
        }
        return extract(handle: handle, entry: entry)
    }
}

// MARK: - APK inspection

struct APKInfo: Sendable {
    var package: String
    var versionName: String?
    var versionCode: Int?
}

/// Reads an APK's package name and version out of its binary
/// AndroidManifest.xml (1.0.59), so an imported APK job carries
/// the identity the host installs it under and its 已安装 state
/// can be proven from the host's own list instead of assumed
/// at dispatch. Fail-closed like IPAInspector.
enum APKInspector {
    static func inspect(_ fileURL: URL) -> APKInfo? {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
        defer { try? handle.close() }
        guard let rawSize = try? handle.seekToEnd() else { return nil }
        let fileSize = Int64(rawSize)
        guard fileSize > 22,
              let data = IPAInspector.androidManifestData(handle: handle, fileSize: fileSize) else {
            return nil
        }
        return parseManifest(data)
    }

    /// Binary XML: string pool + the root element's attributes.
    private static func parseManifest(_ data: Data) -> APKInfo? {
        func u16(_ offset: Int) -> Int {
            guard offset >= 0, offset + 2 <= data.count else { return 0 }
            return Int(data[offset]) | (Int(data[offset + 1]) << 8)
        }
        func u32(_ offset: Int) -> UInt32 {
            guard offset >= 0, offset + 4 <= data.count else { return 0 }
            return UInt32(data[offset])
                | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16)
                | (UInt32(data[offset + 3]) << 24)
        }
        guard u16(0) == 0x0003 else { return nil }
        let total = Int(u32(4))
        var poolBase = 0
        var poolOffsets: [Int] = []
        var poolUTF8 = false
        func poolString(_ index: Int) -> String? {
            guard index >= 0, index < poolOffsets.count else { return nil }
            var p = poolBase + poolOffsets[index]
            guard p >= 0, p < data.count else { return nil }
            if poolUTF8 {
                func readLength() -> Int {
                    let first = Int(data[p]); p += 1
                    if first & 0x80 != 0 {
                        let second = Int(data[p]); p += 1
                        return ((first & 0x7f) << 8) | second
                    }
                    return first
                }
                _ = readLength()
                let byteCount = readLength()
                guard p + byteCount <= data.count else { return nil }
                return String(bytes: data[p..<p + byteCount], encoding: .utf8)
            }
            var length = u16(p); p += 2
            if length & 0x8000 != 0 {
                length = ((length & 0x7fff) << 16) | u16(p); p += 2
            }
            guard p + length * 2 <= data.count else { return nil }
            return String(bytes: data[p..<p + length * 2], encoding: .utf16LittleEndian)
        }
        var offset = 8
        while offset + 8 <= total, offset + 8 <= data.count {
            let type = u16(offset)
            let size = Int(u32(offset + 4))
            guard size > 0 else { break }
            if type == 0x0001 {
                let headerSize = u16(offset + 2)
                let count = Int(u32(offset + 8))
                poolUTF8 = u32(offset + 16) & (1 << 8) != 0
                poolBase = offset + Int(u32(offset + 20))
                poolOffsets = (0..<count).map { Int(u32(offset + headerSize + 4 * $0)) }
            } else if type == 0x0102 {
                guard poolString(Int(u32(offset + 20))) == "manifest" else {
                    return nil
                }
                let attributeStart = u16(offset + 24)
                let attributeSize = u16(offset + 26)
                let attributeCount = u16(offset + 28)
                var package: String?
                var versionName: String?
                var versionCode: Int?
                for i in 0..<attributeCount {
                    let a = offset + 16 + attributeStart + i * attributeSize
                    guard a + 20 <= data.count,
                          let key = poolString(Int(u32(a + 4))) else { continue }
                    let valueType = data[a + 15]
                    let value = u32(a + 16)
                    switch key {
                    case "package":
                        if valueType == 0x03 { package = poolString(Int(value)) }
                    case "versionName":
                        if valueType == 0x03 { versionName = poolString(Int(value)) }
                    case "versionCode":
                        if valueType == 0x10 { versionCode = Int(Int32(bitPattern: value)) }
                    default:
                        break
                    }
                }
                guard let package, !package.isEmpty else { return nil }
                return APKInfo(package: package, versionName: versionName, versionCode: versionCode)
            }
            offset += size
        }
        return nil
    }
}

// MARK: - Link download sheet

struct LinkDownloadSheet: View {
    @EnvironmentObject private var downloads: DownloadEngine
    @Environment(\.dismiss) private var dismiss
    var initialText: String = ""

    @State private var text: String = ""
    @State private var errorText: String?
    @State private var working = false

    private var parsed: Result<ParsedLink, LinkError>? {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : LinkDownloadParser.parse(text)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("下载链接") {
                    TextField("粘贴 IPA 直链或 altstore:// 安装链接", text: $text, axis: .vertical)
                        .lineLimit(2...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                        .onChange(of: text) { _, _ in errorText = nil }
                    Button {
                        if let pasted = UIPasteboard.general.string {
                            text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                    } label: {
                        Label("粘贴剪贴板", systemImage: "doc.on.clipboard")
                    }
                }
                if let parsed {
                    Section("识别结果") {
                        switch parsed {
                        case .success(let link):
                            LabeledContent("名称", value: link.suggestedName)
                            if let version = link.guessedVersion {
                                LabeledContent("版本", value: version)
                            }
                            LabeledContent("来源", value: link.url.host ?? "")
                            Text(link.url.absoluteString)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        case .failure(let error):
                            Text(error.userMessage)
                                .font(.subheadline)
                                .foregroundStyle(.red)
                        }
                    }
                }
                if let errorText {
                    Section {
                        Text(errorText)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    Button {
                        start()
                    } label: {
                        if working {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在解析链接…")
                            }
                        } else {
                            Text("开始下载")
                        }
                    }
                    .disabled(working || parsed == nil)
                    Text("下载完成后会自动发送到容器安装。支持 IPA 直链、altstore:// / sidestore:// 安装链接、itms-services 清单和 GitHub 文件页链接。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .wallpaperFormBackdrop()
            .navigationTitle("链接下载")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                if text.isEmpty { text = initialText }
            }
        }
    }

    private func start() {
        guard let parsed else { return }
        switch parsed {
        case .failure(let error):
            errorText = error.userMessage
        case .success(let link):
            working = true
            errorText = nil
            Task {
                var target = link
                if link.isManifest {
                    switch await LinkDownloadParser.resolveManifest(link.url) {
                    case .success(let ipaURL):
                        target = ParsedLink(
                            url: ipaURL,
                            isManifest: false,
                            suggestedName: link.suggestedName,
                            guessedVersion: link.guessedVersion
                        )
                    case .failure(let error):
                        working = false
                        errorText = error.userMessage
                        return
                    }
                }
                downloads.enqueueLink(
                    url: target.url,
                    name: target.suggestedName,
                    version: target.guessedVersion
                )
                working = false
                dismiss()
            }
        }
    }
}
