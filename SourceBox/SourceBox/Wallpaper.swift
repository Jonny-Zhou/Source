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
/// 1.0.49 (Jonny 18:37 CST, 1.0.48 device test): the
/// wallpaper is only a background image — light/dark
/// follows the system exactly as without one. The 1.0.48
/// brightness-driven forced color scheme locked the UI to
/// the photo's polarity (turning system dark mode off in
/// Control Center left the box dark), so it is removed:
/// no luminance measurement, no preferredColorScheme.
/// Cards keep one simple translucent glass whose fill
/// polarity follows the system color scheme, so the
/// wallpaper shows through and card text stays readable
/// in both appearances.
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
/// blur under a low-opacity fill in the system color
/// scheme's polarity (dark system → dark fill under light
/// text, light system → light fill under dark text; the
/// wallpaper never changes the scheme, 1.0.49). The
/// wallpaper clearly shows through — plain materials read
/// too solid even at ultraThin (1.0.47) — while the fill
/// polarity keeps card text readable. With no wallpaper
/// the surface is exactly the original grouped fill.
struct WallpaperSurfaceModifier<S: Shape>: ViewModifier {
    var shape: S
    @Environment(\.wallpaperActive) private var wallpaperActive
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.background {
            if wallpaperActive {
                // 1.0.52: material stepped up a notch
                // (0.30→0.42 blur, 0.26→0.33 polarity
                // fill) so card text holds over busy
                // photos; the wallpaper still shows
                // clearly through.
                shape.fill(.ultraThinMaterial)
                    .opacity(0.42)
                    .overlay {
                        shape.fill(colorScheme == .dark
                                   ? Color.black.opacity(0.33)
                                   : Color.white.opacity(0.33))
                    }
                    .overlay {
                        shape.stroke(Color.primary.opacity(0.22), lineWidth: 1)
                    }
            } else {
                shape.fill(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
    }
}

/// Contrast aid for bare text sitting directly on the
/// wallpaper (page titles, empty states, hints): a halo
/// in the opposite polarity of the text (system dark
/// scheme → light text with a dark halo, and the reverse
/// in light scheme), keeping glyphs readable over busy
/// areas of the photo. Two layers (1.0.52, Jonny 20:56
/// CST: secondary text washed out over the photo): a
/// tight strong edge plus a soft spread — the text
/// itself is strengthened, the wallpaper is never
/// darkened or covered. Inert with no wallpaper.
struct WallpaperReadableTextModifier: ViewModifier {
    @Environment(\.wallpaperActive) private var wallpaperActive
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if wallpaperActive {
            let halo = colorScheme == .dark ? Color.black : Color.white
            content
                .shadow(color: halo.opacity(0.85), radius: 1.5, x: 0, y: 0.5)
                .shadow(color: halo.opacity(0.5), radius: 5, x: 0, y: 1)
        } else {
            content
        }
    }
}

/// Secondary text on cards over a wallpaper (version
/// lines, source chips, meta rows): system secondary
/// (~60% label) washes out over a photo (Jonny 20:56
/// CST). With a wallpaper the text steps up to near-
/// primary at semibold with the readable halo; with no
/// wallpaper it is exactly `.secondary`, so the default
/// interface Jonny confirmed stays byte-identical.
struct WallpaperSecondaryTextModifier: ViewModifier {
    @Environment(\.wallpaperActive) private var wallpaperActive

    func body(content: Content) -> some View {
        if wallpaperActive {
            content
                .foregroundStyle(Color.primary.opacity(0.85))
                .fontWeight(.semibold)
                .wallpaperReadableText()
        } else {
            content.foregroundStyle(.secondary)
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
            if #available(iOS 26.0, *) {
                content.scrollEdgeEffectHidden(true, for: [.top, .bottom])
            } else {
                // Below iOS 26 there is no scroll edge effect
                // to hide; the wallpaper already shows edge
                // to edge.
                content
            }
        } else {
            content
        }
    }
}

/// Makes the navigation container transparent while a
/// wallpaper is set (1.0.49). SwiftUI paints an opaque
/// container background behind every NavigationStack's
/// content (system background — solid black in dark mode),
/// which covered the root wallpaper layer at rest; the
/// photo only flashed through mid-crossfade while both
/// pages sat at partial opacity (Jonny 18:37/18:38 CST).
/// Clearing the navigation container background removes
/// that opaque layer at its source, so the root backdrop
/// shows through every page stably. With no wallpaper the
/// container keeps its system default, byte-for-byte the
/// pre-wallpaper look Jonny confirmed OK.
struct WallpaperTransparentNavigationModifier: ViewModifier {
    @Environment(\.wallpaperActive) private var wallpaperActive

    func body(content: Content) -> some View {
        if wallpaperActive {
            if #available(iOS 18.0, *) {
                content.containerBackground(Color.clear, for: .navigation)
            } else {
                // iOS 17 has no container-background API
                // (1.0.50 compat): paint the photo as the
                // scroll content's own background instead —
                // it sits above the container background
                // inside the scroll bounds and the backdrop
                // ignores the safe area, so the result is
                // the same full-screen wallpaper.
                content.background { WallpaperBackdrop() }
            }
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

    /// Secondary text strengthened over a wallpaper;
    /// exactly `.secondary` without one. Replaces a
    /// plain `.foregroundStyle(.secondary)` on card
    /// meta lines.
    func wallpaperSecondaryText() -> some View {
        modifier(WallpaperSecondaryTextModifier())
    }

    /// Hides the system scroll edge fade while a wallpaper is
    /// set, so no material band presses over the photo's top.
    func wallpaperScrollEdges() -> some View {
        modifier(WallpaperScrollEdgeModifier())
    }

    /// Clears the navigation container's opaque background
    /// while a wallpaper is set, so the root backdrop shows
    /// through the page at rest, not only mid-transition.
    func wallpaperTransparentNavigation() -> some View {
        modifier(WallpaperTransparentNavigationModifier())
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
