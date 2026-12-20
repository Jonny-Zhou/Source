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

/// Full-bleed page backdrop. With a wallpaper set the photo
/// IS the background, edge to edge, with nothing generated
/// over it (1.0.46, Jonny: no white/black layer on top — the
/// 1.0.44 scrim read as an immersive tint the box never had;
/// readability now comes from the cards' own translucent
/// material). Without a wallpaper it is exactly the system
/// grouped background the box always used, following
/// light/dark — restoring the default returns the original
/// look untouched.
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

    var body: some View {
        Group {
            if let image = wallpaper.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                Color(uiColor: .systemGroupedBackground)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .clipped()
    }
}

/// Form variant of the backdrop. Only while a wallpaper is
/// set does it hide the form's own grouped background so the
/// photo shows through the sections; with no wallpaper the
/// form is left completely untouched, exactly as it was
/// before the wallpaper feature (1.0.46).
private struct WallpaperFormBackdropModifier: ViewModifier {
    @EnvironmentObject private var wallpaper: WallpaperStore

    func body(content: Content) -> some View {
        if wallpaper.image != nil {
            content
                .scrollContentBackground(.hidden)
                .background { WallpaperBackdrop() }
        } else {
            content
        }
    }
}

/// Card/bar surface that follows the wallpaper state: the
/// original grouped fill while no wallpaper is set, and a
/// translucent material over a wallpaper so the photo reads
/// through the surface while its text stays on a blurred,
/// readable layer (1.0.46). 1.0.47: thinMaterial still read
/// too opaque over the photo (Jonny: 透明度不够）, so the
/// wallpaper branch drops to ultraThinMaterial — the photo
/// shows through clearly and the blur keeps text readable.
struct WallpaperSurfaceModifier<S: Shape>: ViewModifier {
    var shape: S
    @Environment(\.wallpaperActive) private var wallpaperActive

    func body(content: Content) -> some View {
        content.background {
            if wallpaperActive {
                shape.fill(.ultraThinMaterial)
            } else {
                shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
    }
}

/// Removes the system scroll edge effect while a wallpaper is
/// set (1.0.47). iOS 26 paints a material fade band along the
/// top (and bottom) safe-area edge of every scroll container;
/// over a photo that band reads as a tinted press layer over
/// the wallpaper's top — Jonny's "顶部蓝色压层" — even though
/// no overlay exists in code. Hiding the edge effect leaves
/// the wallpaper exactly as-is, edge to edge. With no
/// wallpaper the scroll views keep the system default,
/// unchanged from before the wallpaper feature.
struct WallpaperScrollEdgeModifier: ViewModifier {
    @Environment(\.wallpaperActive) private var wallpaperActive

    func body(content: Content) -> some View {
        if wallpaperActive {
            content.scrollEdgeEffectHidden(true, for: [.top, .bottom])
        } else {
            content
        }
    }
}

extension View {
    /// Paints the wallpaper backdrop behind a page or sheet.
    func wallpaperBackdrop() -> some View {
        background { WallpaperBackdrop() }
    }

    /// Form variant: hides the form's own grouped background so
    /// the wallpaper shows through its sections (only while a
    /// wallpaper is set; otherwise the form is untouched).
    func wallpaperFormBackdrop() -> some View {
        modifier(WallpaperFormBackdropModifier())
    }

    /// Grouped-fill surface that turns into translucent
    /// material over a custom wallpaper.
    func wallpaperSurface<S: Shape>(_ shape: S) -> some View {
        modifier(WallpaperSurfaceModifier(shape: shape))
    }

    /// Hides the system scroll edge fade while a wallpaper is
    /// set, so no material band presses over the photo's top.
    func wallpaperScrollEdges() -> some View {
        modifier(WallpaperScrollEdgeModifier())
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
