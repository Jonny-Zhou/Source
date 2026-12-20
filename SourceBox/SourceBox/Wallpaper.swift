import SwiftUI
import UIKit

/// Custom wallpaper (1.0.44): the user picks a photo from the
/// home + menu; it becomes the backdrop of every page. The
/// image is downscaled once and stored as JPEG under
/// Application Support/SourceBoxState so it survives relaunch.
/// Clearing it returns to the system grouped background, which
/// follows light/dark automatically — the default look.
///
/// 1.0.48 model (Jonny 18:27 CST, after three rounds of
/// display bugs from layered per-page backdrops): the
/// wallpaper IS the main background. One backdrop layer at
/// the window root fills the whole screen including the
/// status-bar safe area; every page above it is transparent
/// and simply shows it through. No per-page backdrops, no
/// overlay layers. Restoring the default puts back the
/// original system black/white grouped background untouched.
///
/// Text contrast over a photo cannot follow the system
/// appearance — a bright photo in dark mode made white
/// titles invisible (1.0.47 screenshots). While a wallpaper
/// is set the whole UI takes the appearance matching the
/// photo's measured brightness (bright photo → light UI,
/// dark photo → dark UI, status bar included), so primary
/// text, card glass and the Dock all stay readable on the
/// photo. Cards use one simple translucent glass (light
/// blur + low-opacity fill in the matching polarity) so the
/// wallpaper clearly shows through and the card itself
/// carries the contrast.
final class WallpaperStore: ObservableObject {
    @Published private(set) var image: UIImage?
    /// Average luminance (0...1) of the current wallpaper,
    /// measured once when the image is set or loaded.
    @Published private(set) var luminance: Double = 0

    /// Whether the wallpaper reads as a bright photo; drives
    /// the light/dark UI polarity while it is set.
    var isBright: Bool { luminance > 0.55 }

    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appending(path: "SourceBoxState", directoryHint: .isDirectory)
            .appending(path: "wallpaper.jpg")
    }

    init() {
        if let loaded = UIImage(contentsOfFile: fileURL.path) {
            image = loaded
            luminance = Self.measuredLuminance(of: loaded)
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
            luminance = Self.measuredLuminance(of: scaled)
        } catch {
            // A failed write leaves the previous wallpaper (or
            // the default) untouched rather than half-applied.
        }
    }

    func clear() {
        try? FileManager.default.removeItem(at: fileURL)
        image = nil
        luminance = 0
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

    /// Average luminance of the photo, sampled from a 24×24
    /// reduction. One number decides the UI polarity over the
    /// wallpaper: bright photos get dark text on light glass,
    /// dark photos the reverse.
    private static func measuredLuminance(of image: UIImage) -> Double {
        let side = 24
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let reduced = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        guard let cg = reduced.cgImage,
              let data = cg.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return 0 }
        let bytesPerPixel = cg.bitsPerPixel / 8
        guard bytesPerPixel >= 3 else { return 0 }
        var total = 0.0
        var count = 0
        for y in 0..<cg.height {
            for x in 0..<cg.width {
                let offset = y * cg.bytesPerRow + x * bytesPerPixel
                let r = Double(bytes[offset]) / 255
                let g = Double(bytes[offset + 1]) / 255
                let b = Double(bytes[offset + 2]) / 255
                total += 0.299 * r + 0.587 * g + 0.114 * b
                count += 1
            }
        }
        return count > 0 ? total / Double(count) : 0
    }
}

/// The one root background layer (1.0.48). It sits behind
/// everything at the window root and fills the full screen
/// including the status-bar safe area — the earlier
/// per-page `.background` backdrops were clipped to each
/// page's safe-area bounds (composited page layers), leaving
/// a white/black block across the status bar where the
/// wallpaper never reached. With a wallpaper set the photo
/// IS the background, edge to edge, nothing generated over
/// it. Without one it is exactly the system grouped
/// background the box always used, following light/dark —
/// restoring the default returns the original look.
///
/// Sheets still use this as their own background: a sheet is
/// a separate presentation layer the root backdrop cannot
/// show through.
struct WallpaperBackdrop: View {
    @EnvironmentObject private var wallpaper: WallpaperStore

    var body: some View {
        GeometryReader { geo in
            Group {
                if let image = wallpaper.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    Color(uiColor: .systemGroupedBackground)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// Form variant of the backdrop (sheets). Only while a
/// wallpaper is set does it hide the form's own grouped
/// background so the photo shows through the sections; with
/// no wallpaper the form is left completely untouched,
/// exactly as it was before the wallpaper feature (1.0.46).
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

/// The one card/bar glass over a wallpaper (1.0.48): a light
/// blur under a low-opacity fill in the polarity matching
/// the photo (the root forces the color scheme to the
/// photo's brightness, so light scheme here always means a
/// bright photo). The wallpaper clearly shows through —
/// plain materials read too solid even at ultraThin
/// (1.0.47) — while the fill polarity keeps card text
/// readable. With no wallpaper the surface is exactly the
/// original grouped fill.
struct WallpaperSurfaceModifier<S: Shape>: ViewModifier {
    var shape: S
    @Environment(\.wallpaperActive) private var wallpaperActive
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background {
            if wallpaperActive {
                shape.fill(.ultraThinMaterial)
                    .opacity(0.30)
                    .overlay {
                        shape.fill(colorScheme == .dark
                                   ? Color.black.opacity(0.26)
                                   : Color.white.opacity(0.26))
                    }
                    .overlay {
                        shape.stroke(Color.primary.opacity(0.18), lineWidth: 1)
                    }
            } else {
                shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
    }
}

/// Contrast aid for bare text sitting directly on the
/// wallpaper (page titles, empty states, hints): a soft
/// halo in the opposite polarity of the text. The forced
/// color scheme already picks dark text on bright photos
/// and light text on dark ones; the halo keeps glyphs
/// readable over busy mid-tone areas of the photo. Inert
/// with no wallpaper.
struct WallpaperReadableTextModifier: ViewModifier {
    @Environment(\.wallpaperActive) private var wallpaperActive
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if wallpaperActive {
            content.shadow(color: colorScheme == .dark
                           ? Color.black.opacity(0.55)
                           : Color.white.opacity(0.55),
                           radius: 3, x: 0, y: 1)
        } else {
            content
        }
    }
}

/// Removes the system scroll edge effect while a wallpaper
/// is set (1.0.47). iOS 26 paints a material fade band along
/// the top (and bottom) safe-area edge of every scroll
/// container; over a photo that band reads as a tinted
/// press layer over the wallpaper's top. Hiding the edge
/// effect leaves the wallpaper exactly as-is, edge to edge.
/// With no wallpaper the scroll views keep the system
/// default, unchanged from before the wallpaper feature.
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
    /// Paints the wallpaper backdrop behind a sheet (pages
    /// rely on the single root backdrop instead, 1.0.48).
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
    /// glass over a custom wallpaper.
    func wallpaperSurface<S: Shape>(_ shape: S) -> some View {
        modifier(WallpaperSurfaceModifier(shape: shape))
    }

    /// Contrast halo for bare text over the wallpaper.
    func wallpaperReadableText() -> some View {
        modifier(WallpaperReadableTextModifier())
    }

    /// Hides the system scroll edge fade while a wallpaper is
    /// set, so no material band presses over the photo's top.
    func wallpaperScrollEdges() -> some View {
        modifier(WallpaperScrollEdgeModifier())
    }
}

/// Whether a custom wallpaper is active, for surfaces that go
/// translucent over it (app cards).
private struct WallpaperActiveKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var wallpaperActive: Bool {
        get { self[WallpaperActiveKey.self] }
        set { self[WallpaperActiveKey.self] = newValue }
    }
}
