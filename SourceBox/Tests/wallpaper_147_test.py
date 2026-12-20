#!/usr/bin/env python3
"""wallpaper_147: top press layer + card transparency (1.0.47).

Jonny 18:19 CST 2026-12-20, three points:
1. Light mode still shows an immersive press layer over the
   wallpaper's top (blue band). No overlay exists in code —
   it is the iOS 26 scroll edge effect material band along
   the top safe-area edge of every scroll container. Hide
   the edge effect while a wallpaper is set so the photo
   shows as-is; no-wallpaper pages keep the system default.
2. App cards over a wallpaper are not transparent enough:
   thinMaterial -> ultraThinMaterial.
3. Source cards still read solid: ultraThinMaterial under
   a lighter tint (0.48/0.22) so the wallpaper clearly
   shows through while the source color identity remains.
Without a wallpaper everything stays exactly as before.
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
wall = open(base + "Wallpaper.swift").read()
root = open(base + "RootView.swift").read()
sources = open(base + "SourcesView.swift").read()
apps = open(base + "AppsView.swift").read()
updates = open(base + "UpdatesView.swift").read()
downloads = open(base + "DownloadsView.swift").read()
components = open(base + "Components.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# 1) Top press layer: scroll edge effect hidden over wallpaper
check("scroll edge modifier exists",
      "WallpaperScrollEdgeModifier" in wall
      and "scrollEdgeEffectHidden(true, for: [.top, .bottom])" in wall)
check("scroll edge hiding gated on wallpaper",
      "if wallpaperActive {" in wall.split("WallpaperScrollEdgeModifier")[1])
check("scroll edges helper exposed",
      "func wallpaperScrollEdges() -> some View" in wall)
check("sources list hides edge effect", ".wallpaperScrollEdges()" in sources)
check("apps scroll hides edge effect", ".wallpaperScrollEdges()" in apps)
check("updates scroll hides edge effect", ".wallpaperScrollEdges()" in updates)
check("downloads scroll hides edge effect", ".wallpaperScrollEdges()" in downloads)
check("every backdrop scroll container hides edges",
      sources.count(".wallpaperScrollEdges()") == sources.count(".wallpaperBackdrop()")
      and apps.count(".wallpaperScrollEdges()") == apps.count(".wallpaperBackdrop()")
      and updates.count(".wallpaperScrollEdges()") == updates.count(".wallpaperBackdrop()")
      and downloads.count(".wallpaperScrollEdges()") == downloads.count(".wallpaperBackdrop()"))
# Still no generated overlay over the photo
check("no white scrim", "Color.white.opacity(0.35)" not in wall)
check("no black scrim", "Color.black.opacity(0.45)" not in wall)
check("backdrop no colorScheme overlay", "colorScheme" not in wall)
check("wallpaper image is the background",
      "if let image = wallpaper.image {" in wall and ".scaledToFill()" in wall)
check("default backdrop still system grouped",
      "Color(uiColor: .systemGroupedBackground)" in wall)

# 2) App cards + surfaces: ultraThin over wallpaper
check("app card ultraThin over wallpaper",
      ".fill(.ultraThinMaterial)" in components)
check("app card no thinMaterial left", ".thinMaterial" not in components)
check("app card original fill without wallpaper",
      ".fill(Color(uiColor: .secondarySystemGroupedBackground))" in components)
check("surface modifier ultraThin branch",
      "shape.fill(.ultraThinMaterial)" in wall)
check("surface modifier no thinMaterial left", ".thinMaterial" not in wall)
check("surface modifier original branch",
      "shape.fill(Color(uiColor: .secondarySystemGroupedBackground))" in wall)

# 3) Source cards: clearly translucent over wallpaper
check("source card ultraThin base", ".fill(.ultraThinMaterial)" in sources)
check("source card tint lighter over wallpaper",
      "tint.opacity(record.enabled ? 0.48 : 0.22)" in sources)
check("source card old 0.72 tint gone",
      "tint.opacity(record.enabled ? 0.72" not in sources)
check("source card original tint without wallpaper",
      "tint.opacity(record.enabled ? 1 : 0.45)" in sources)
check("source card rim over wallpaper",
      "strokeBorder(Color.white.opacity(0.18), lineWidth: 1)" in sources)

# 1.0.45/1.0.46 invariants retained
check("sources list backdrop", ".wallpaperBackdrop()" in sources)
check("apps scroll backdrop", ".wallpaperBackdrop()" in apps)
check("root backdrop retained", ".background { WallpaperBackdrop() }" in root)
check("root still publishes wallpaperActive",
      ".environment(\\.wallpaperActive, wallpaper.image != nil)" in root)
check("form backdrop gated on wallpaper",
      "WallpaperFormBackdropModifier" in wall
      and "if wallpaper.image != nil {" in wall)
check("restore clears wallpaper", "wallpaper.clear()" in sources)

# Version
check("version 1.0.47", "MARKETING_VERSION = 1.0.47;" in pbx)
check("build 51", "CURRENT_PROJECT_VERSION = 51;" in pbx)
check("old version gone", "1.0.46" not in pbx)

print(f"{passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
