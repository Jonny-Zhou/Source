import SwiftUI
import UIKit

/// Custom wallpaper (1.0.44): the user picks a photo from the
/// home + menu; it becomes the backdrop of every page. The
/// image is downscaled once and stored as JPEG under
/// Application Support/SourceBoxState so it survives relaunch.
/// Clearing it returns to the system grouped background, which
/// follows light/dark automatically — the default look.
final class WallpaperStore: ObservableObject {
    @Published private(set) var image: UIImage?

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appending(path: "SourceBoxState", directoryHint: .isDirectory)
            .appending(path: "wallpaper.jpg")
    }

    init() {
        if let loaded = UIImage(contentsOfFile: fileURL.path) {
            image = loaded
        }
    }

    /// Stores a picked photo as the wallpaper. The longest side
    /// is capped so a 48MP original never sits in memory at full
    /// size behind every page; 1800pt still covers the tallest
    /// phone screen at fill scale.
    func setImage(from data: Data) {
        guard let picked = UIImage(data: data) else { return }
        let scaled = Self.downscaled(picked, maxDimension: 1800)
        guard let jpeg = scaled.jpegData(compressionQuality: 0.85) else { return }
        let url = fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        do {
            try jpeg.write(to: url, options: .atomic)
            image = scaled
        } catch {
            // A failed write leaves the previous wallpaper (or
            // the default) untouched rather than half-applied.
        }
    }

    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
        image = nil
    }

    private static func downscaled(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension else { return image }
        let scale = maxDimension / longest
        let target = CGSize(width: (size.width * scale).rounded(),
                            height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

/// Full-bleed page backdrop: the wallpaper photo under a light
/// scrim (white in light mode, black in dark) so card text
/// stays readable over busy photos; without a wallpaper it is
/// exactly the system grouped background the box always used.
///
/// 1.0.45: the backdrop must live INSIDE each page (on its
/// List/ScrollView), not only behind the root ZStack. Every
/// tab page is a NavigationStack composited as one layer for
/// the crossfade, and that layer paints an opaque background
/// over anything behind the stack — the root backdrop only
/// showed through mid-fade, when the pages were translucent.
/// Each page now carries its own backdrop (the pattern the
/// pushed detail page already used), so the wallpaper is
/// stable at rest on every page. The root backdrop stays for
/// the dock's glass sampling and the safe-area edges.
struct WallpaperBackdrop: View {
    @EnvironmentObject private var wallpaper: WallpaperStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
            if let image = wallpaper.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                colorScheme == .dark
                    ? Color.black.opacity(0.45)
                    : Color.white.opacity(0.35)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .clipped()
    }
}

extension View {
    /// Paints the wallpaper backdrop behind a page or sheet.
    func wallpaperBackdrop() -> some View {
        background { WallpaperBackdrop() }
    }

    /// Form variant: hides the form's own grouped background so
    /// the wallpaper shows through its sections.
    func wallpaperFormBackdrop() -> some View {
        scrollContentBackground(.hidden)
            .background { WallpaperBackdrop() }
    }
}

/// Whether a custom wallpaper is active, for surfaces that go
/// slightly translucent over it (app cards).
private struct WallpaperActiveKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var wallpaperActive: Bool {
        get { self[WallpaperActiveKey.self] }
        set { self[WallpaperActiveKey.self] = newValue }
    }
}
