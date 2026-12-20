#!/usr/bin/env python3
"""wallpaper_149: unforce color scheme + transparent navigation (1.0.49).

Jonny 18:37/18:38 CST 2026-12-20 (1.0.48 device test + video):
(1) after setting a wallpaper the UI was locked dark — turning
system dark mode off in Control Center left the box dark. Cause:
1.0.48 forced preferredColorScheme from the photo's measured
luminance. Fix: wallpaper is only a background image; light/dark
follows the system. Luminance logic removed entirely.
(2) the wallpaper never applied to the background — it only
faintly flashed during page-switch crossfades, static background
solid black/color. Cause: SwiftUI paints an opaque container
background behind NavigationStack content, covering the root
backdrop at rest; mid-crossfade both pages sit at partial
opacity so the photo briefly showed through. Fix: clear the
navigation container background while a wallpaper is set
(containerBackground(.clear, for: .navigation)) on every tab
page and pushed/detail page, eradicating the opaque layer.

Constraint: the no-wallpaper default UI was device-confirmed OK
("不要再动了") — every fix is gated on wallpaperActive, the
default branches stay byte-identical.

Four-cell audit enforced: (no wallpaper / wallpaper) x
(light / dark) per page — background reach, scheme freedom,
card glass, scroll edges, Dock.
"""
import os

passed = failed = 0
def check(name, cond):
    global passed, failed
    if cond:
        passed += 1
    else:
        failed += 1
        print("FAIL:", name)

base = os.path.expanduser("~/workspace/SourceBox/SourceBox/")
def rd(f): return open(base + f).read()
wall = rd("Wallpaper.swift")
app = rd("SourceBoxApp.swift")
root = rd("RootView.swift")
sources = rd("SourcesView.swift")
apps = rd("AppsView.swift")
updates = rd("UpdatesView.swift")
downloads = rd("DownloadsView.swift")
components = rd("Components.swift")
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# --- Fix 1: scheme follows system, brightness logic gone ---
check("no preferredColorScheme call", ".preferredColorScheme(" not in app)
check("no luminance measurement", "measuredLuminance" not in wall and "var luminance" not in wall and "luminance =" not in wall)
check("no isBright polarity", "isBright" not in wall and "isBright" not in app)
check("no brightness threshold", "luminance > 0.55" not in wall and "> 0.55" not in wall)
check("wallpaper store only holds image",
      "@Published private(set) var image: UIImage?" in wall
      and wall.count("@Published") == 1)
check("scheme freedom documented", "no preferredColorScheme" in app)

# --- Fix 2: navigation container transparent in wallpaper mode ---
check("transparent navigation modifier exists",
      "struct WallpaperTransparentNavigationModifier" in wall
      and "content.containerBackground(Color.clear, for: .navigation)" in wall)
check("transparent navigation gated on wallpaperActive",
      wall.count("if wallpaperActive") >= 1
      and "func wallpaperTransparentNavigation()" in wall)
check("sources tab transparent", sources.count(".wallpaperTransparentNavigation()") >= 2)
check("source detail transparent",
      sources.index(".wallpaperTransparentNavigation()", sources.index("struct SourceAppsView")) > sources.index("struct SourceAppsView"))
check("apps tab transparent", apps.count(".wallpaperTransparentNavigation()") >= 1)
check("app detail transparent",
      apps.index(".wallpaperTransparentNavigation()", apps.index("struct AppDetailView")) > apps.index("struct AppDetailView"))
check("updates tab transparent", updates.count(".wallpaperTransparentNavigation()") == 1)
check("downloads tab transparent", downloads.count(".wallpaperTransparentNavigation()") == 1)
check("root backdrop still single root layer",
      "ZStack {\n                WallpaperBackdrop()\n                RootView(pendingTab: $pendingTab)" in app)
check("backdrop ignores safe area (reaches status bar)",
      ".ignoresSafeArea()" in wall and "GeometryReader" in wall)
check("sources list background hidden", ".scrollContentBackground(.hidden)" in sources)
check("scroll edges hidden in wallpaper mode",
      "content.scrollEdgeEffectHidden(true, for: [.top, .bottom])" in wall)

# --- Default path untouched (no wallpaper: light & dark) ---
check("no-wallpaper backdrop is system grouped background",
      "Color(uiColor: .systemGroupedBackground)" in wall)
check("surface no-wallpaper branch original",
      "shape.fill(Color(uiColor: .secondarySystemGroupedBackground))" in wall)
check("app card no-wallpaper branch original",
      ".fill(Color(uiColor: .secondarySystemGroupedBackground))" in components)
check("source card no-wallpaper branch original",
      ".fill(tint.opacity(record.enabled ? 1 : 0.45))" in sources)
check("form backdrop only in wallpaper mode",
      "if wallpaper.image != nil {" in wall and ".scrollContentBackground(.hidden)" in wall)
check("transparent nav inert without wallpaper",
      "struct WallpaperTransparentNavigationModifier: ViewModifier {\n    @Environment(\\.wallpaperActive) private var wallpaperActive\n\n    func body(content: Content) -> some View {\n        if wallpaperActive {" in wall)
check("readable text inert without wallpaper",
      "struct WallpaperReadableTextModifier" in wall and "if wallpaperActive {" in wall)

# --- Wallpaper mode both schemes: glass polarity follows system ---
check("surface glass follows system scheme",
      "colorScheme == .dark" in wall and "Color.black.opacity(0.26)" in wall and "Color.white.opacity(0.26)" in wall)
check("app card glass follows system scheme",
      "colorScheme == .dark" in components and ".opacity(0.30)" in components)
check("source card text follows system primary in wallpaper mode",
      "wallpaperActive ? Color.primary : .white" in sources)
check("no generated scrim over photo",
      "Color.white.opacity(0.35)" not in wall and "Color.black.opacity(0.45)" not in wall)
check("dock unchanged (glass, scheme-adaptive)",
      "glassEffect(.regular, in: Capsule())" in root)

# --- Version pins ---
check("version 1.0.49", pbx.count("MARKETING_VERSION = 1.0.49;") == 2)
check("build 53", pbx.count("CURRENT_PROJECT_VERSION = 53;") == 2)

print(f"{passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
