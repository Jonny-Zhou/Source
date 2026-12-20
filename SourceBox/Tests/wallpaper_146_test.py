#!/usr/bin/env python3
"""wallpaper_146: wallpaper without the tint layer (1.0.46).

Jonny 17:29 CST 2026-12-20: the box picked up an immersive
tint it never had. The 1.0.44 scrim (white 35% / black 45%
over the photo) is removed — with a wallpaper set the photo
is the background as-is, and readability comes from the
cards' own translucent material. With no wallpaper set,
everything is exactly the pre-wallpaper look: grouped
background, opaque cards, untouched forms. Restoring the
default returns that original look.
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

# No generated white/black layer over the wallpaper
check("no white scrim", "Color.white.opacity(0.35)" not in wall)
check("no black scrim", "Color.black.opacity(0.45)" not in wall)
check("backdrop no colorScheme overlay", "colorScheme" not in wall)
check("wallpaper image is the background",
      "if let image = wallpaper.image {" in wall and ".scaledToFill()" in wall)
check("default backdrop still system grouped",
      "Color(uiColor: .systemGroupedBackground)" in wall)
check("backdrop still ignores safe area + clipped",
      ".ignoresSafeArea()" in wall and ".clipped()" in wall)
check("wallpaper image explicit fill frame",
      ".frame(maxWidth: .infinity, maxHeight: .infinity)" in wall)

# Forms untouched without a wallpaper
check("form backdrop gated on wallpaper",
      "WallpaperFormBackdropModifier" in wall
      and "if wallpaper.image != nil {" in wall)
check("form bg hidden only in gated branch",
      wall.count("scrollContentBackground(.hidden)") == 1)

# Cards: material over wallpaper, original fill without
check("app card material over wallpaper",
      ".fill(.thinMaterial)" in components)
check("app card original fill without wallpaper",
      ".fill(Color(uiColor: .secondarySystemGroupedBackground))" in components)
check("old 0.86 card translucency gone", "0.86" not in components)
check("card branches on wallpaperActive",
      "if wallpaperActive {" in components)

# Shared surface: material over wallpaper, grouped fill without
check("surface modifier material branch",
      "shape.fill(.thinMaterial)" in wall)
check("surface modifier original branch",
      "shape.fill(Color(uiColor: .secondarySystemGroupedBackground))" in wall)
check("search field uses surface",
      apps.count(".wallpaperSurface(") >= 5)
check("updates banners use surface",
      updates.count(".wallpaperSurface(") >= 2)
check("source detail blocks use surface",
      sources.count(".wallpaperSurface(") >= 6)
check("toggle buttons use surface",
      components.count(".wallpaperSurface(") >= 2)
check("no opaque grouped surfaces left on pages",
      "secondarySystemGroupedBackground" not in apps
      and "secondarySystemGroupedBackground" not in updates
      and "secondarySystemGroupedBackground" not in sources)

# Source cards: translucent tint over material, opaque without
check("source card reads wallpaperActive",
      "@Environment(\\.wallpaperActive) private var wallpaperActive" in sources)
check("source card tint translucent over wallpaper",
      "tint.opacity(record.enabled ? 0.72 : 0.32)" in sources)
check("source card original tint without wallpaper",
      "tint.opacity(record.enabled ? 1 : 0.45)" in sources)

# 1.0.45 layering fix retained
check("sources list backdrop", ".wallpaperBackdrop()" in sources)
check("apps scroll backdrop", ".wallpaperBackdrop()" in apps)
check("updates scroll backdrop", ".wallpaperBackdrop()" in updates)
check("downloads scroll backdrop", ".wallpaperBackdrop()" in downloads)
check("root backdrop retained", ".background { WallpaperBackdrop() }" in root)
check("root still publishes wallpaperActive",
      ".environment(\\.wallpaperActive, wallpaper.image != nil)" in root)

# Menu + restore unchanged
menu_at = sources.index('Label("设置壁纸", systemImage: "photo")')
restore_at = sources.index('Label("恢复默认壁纸", systemImage: "arrow.counterclockwise")')
check("restore sits below set-wallpaper", restore_at > menu_at)
check("restore only when wallpaper set", "if wallpaper.image != nil {" in sources[:restore_at])
check("restore clears wallpaper", "wallpaper.clear()" in sources)

# Version
check("version 1.0.46", "MARKETING_VERSION = 1.0.46;" in pbx)
check("build 50", "CURRENT_PROJECT_VERSION = 50;" in pbx)

print(f"{passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
