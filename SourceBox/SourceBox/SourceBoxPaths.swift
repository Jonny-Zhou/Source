import Foundation

/// Shared storage roots for both SourceBox forms (guest app and
/// LiveContainer AddOn dylib — one codebase, two entry points).
///
/// Guest app: Library/Application Support, as always.
/// AddOn: the process is LiveContainer itself, so everything
/// SourceBox owns lives under Documents/SourceBox/ in the host
/// container instead of polluting the host's Application Support.
enum SourceBoxPaths {
    /// Plugin-form version. Kept in step with the guest app
    /// version on every release (功能同步); the guest reads its
    /// version from its bundle, the dylib has no bundle.
    static let addOnVersion = "1.0.111"
    static let addOnBuild = "118"
    static let addOnBuildDate = "2026-12-29"

    /// Install mode (1.0.100, Jonny): silent = download then
    /// auto-send to host + auto-settle; standard （默认安装） =
    /// download only, user taps 发送安装 on the downloads page.
    /// Default silent keeps pre-1.0.100 behaviour. Persisted per
    /// form (guest defaults vs host defaults for the add-on).
    static var silentInstall: Bool {
        get { UserDefaults.standard.object(forKey: "sourcebox.installMode") as? String != "standard" }
        set { UserDefaults.standard.set(newValue ? "silent" : "standard", forKey: "sourcebox.installMode") }
    }

    static var isAddOn: Bool {
        #if SOURCEBOX_ADDON
        return true
        #else
        return false
        #endif
    }

    /// Base directory all SourceBox state hangs off.
    static var base: URL {
        let fm = FileManager.default
        #if SOURCEBOX_ADDON
        let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let root = documents.appending(path: "SourceBox", directoryHint: .isDirectory)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root
        #else
        return fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        #endif
    }

    static var downloads: URL {
        let dir = base.appending(path: "Downloads", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
