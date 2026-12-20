//
//  VersionCompare.swift
//  DownloadEngine/Reference
//
//  SourceBox 参考实现（SourceBoxDownloadEngine.swift）用到的
//  版本比较工具，从 SourceBox Models.swift 抽出的最小集
//  （compare / isNewer / components）。盒子原版另有依赖
//  CatalogApp 的 compareKeys，属目录排序逻辑，不随引擎走，
//  未收录。
//

import Foundation

enum VersionCompare {
    /// Returns .orderedAscending when lhs < rhs.
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = components(lhs)
        let b = components(rhs)
        let count = max(a.numbers.count, b.numbers.count)
        for i in 0..<count {
            let x = i < a.numbers.count ? a.numbers[i] : 0
            let y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x < y ? .orderedAscending : .orderedDescending }
        }
        if a.suffix == b.suffix { return .orderedSame }
        if a.suffix.isEmpty { return .orderedDescending }
        if b.suffix.isEmpty { return .orderedAscending }
        return a.suffix < b.suffix ? .orderedAscending : .orderedDescending
    }

    static func isNewer(version: String, build: String?, than installedVersion: String, installedBuild: String?) -> Bool {
        switch compare(version, installedVersion) {
        case .orderedDescending: return true
        case .orderedAscending: return false
        case .orderedSame:
            guard let build, let installedBuild,
                  let b = Int(build), let ib = Int(installedBuild) else { return false }
            return b > ib
        }
    }

    static func components(_ version: String) -> (numbers: [Int], suffix: String) {
        let trimmed = version.trimmingCharacters(in: .whitespaces)
        var numbers: [Int] = []
        var suffix = ""
        for part in trimmed.split(separator: ".", omittingEmptySubsequences: false) {
            let digits = part.prefix { $0.isNumber }
            if digits.count == part.count, let n = Int(digits) {
                numbers.append(n)
            } else {
                if let n = Int(digits) { numbers.append(n) }
                suffix = String(part.dropFirst(digits.count))
                break
            }
        }
        return (numbers, suffix.lowercased())
    }
}
