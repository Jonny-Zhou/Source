#!/usr/bin/env python3
"""wallpaper_148: root-single-wallpaper model + full audit (1.0.48).

Jonny 18:25/18:26/18:27 CST 2026-12-20: 1.0.47 still showed
(1) a white (light) / black (dark) block across the status
bar — the wallpaper never reached the top safe area;
(2) cards still too opaque; (3) the source-detail title and
description invisible on a bright wallpaper in dark mode.
His model: the wallpaper IS the main background — one root
layer full-bleed including the status-bar safe area, pages
transparent over it, no per-page backdrops or overlays;
default restore = the original system black/white. Cards
use one simple translucent glass; text contrast follows the
photo's measured brightness (forced color scheme), carried
by the cards plus a halo for bare titles.

Audit matrix enforced here: every page x (no wallpaper /
wallpaper) x (light / dark) — background reach, top block,
card translucency, title/body contrast, scroll edges, Dock.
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

# --- Root single wallpaper (all pages, both appearances) ---
check("root backdrop layer in App ZStack",
      "ZStack {\n                WallpaperBackdrop()\n                RootView(pendingTab: $pendingTab)" in app)
check("backdrop ignores safe area (reaches status bar)",
      ".ignoresSafeArea()" in wall and "GeometryReader" in wall)
check("backdrop fills geometry exactly",
      ".frame(width: geo.size.width, height: geo.size.height)" in wall)
check("no-wallpaper backdrop is system grouped background",
      "Color(uiColor: .systemGroupedBackground)" in wall)
check("RootView no longer carries its own backdrop",
      "WallpaperBackdrop()" not in root)
check("tab pages carry no per-page backdrop",
      downloads.count(".wallpaperBackdrop()") == 0
      and updates.count(".wallpaperBackdrop()") == 0)
check("apps tab page transparent (backdrop only in detail sheet)",
      apps.count(".wallpaperBackdrop()") == 1
      and apps.index(".wallpaperBackdrop()") > apps.index("struct AppDetailView"))
check("sources: backdrop only in intro/error sheets",
      sources.count(".wallpaperBackdrop()") == 2
      and sources.index(".wallpaperBackdrop()") > sources.index("showDescription"))
check("no generated scrim over photo",
      "Color.white.opacity(0.35)" not in wall and "Color.black.opacity(0.45)" not in wall)

# --- Brightness-driven polarity (light/dark both fixed) ---
check("luminance measured", "measuredLuminance" in wall and "0.299" in wall)
check("bright threshold", "luminance > 0.55" in wall)
check("preferredColorScheme follows photo, nil without",
      ".preferredColorScheme(wallpaper.image == nil ? nil : (wallpaper.isBright ? .light : .dark))" in app)
check("luminance recomputed on set and load",
      wall.count("luminance = Self.measuredLuminance") == 2)

# --- Card glass (translucency + contrast) ---
check("surface glass: light blur + low fill",
      ".opacity(0.30)" in wall and "Color.black.opacity(0.26)" in wall and "Color.white.opacity(0.26)" in wall)
check("surface no-wallpaper branch original",
      "shape.fill(Color(uiColor: .secondarySystemGroupedBackground))" in wall)
check("app card glass matches surface",
      ".opacity(0.30)" in components and "Color.black.opacity(0.26)" in components)
check("app card no-wallpaper branch original",
      "secondarySystemGroupedBackground" in components)
check("source card tint lowered", "tint.opacity(record.enabled ? 0.30 : 0.14)" in sources)
check("source card text adaptive over wallpaper",
      "wallpaperActive ? Color.primary : .white" in sources
      and "wallpaperActive ? .orange : .yellow" in sources)
check("source card no-wallpaper text stays white on tint",
      ": .white)" in sources and "tint.opacity(record.enabled ? 1 : 0.45)" in sources)
check("no bare ultraThin-only card branch left",
      ".fill(.ultraThinMaterial)\n                        .overlay" not in components)

# --- Bare-text contrast (titles/descriptions/empty states) ---
check("readable-text halo modifier", "WallpaperReadableTextModifier" in wall
      and "Color.black.opacity(0.55)" in wall and "Color.white.opacity(0.55)" in wall)
check("page titles haloed", components.count(".wallpaperReadableText()") >= 2)
check("sources header haloed", sources.count(".wallpaperReadableText()") >= 3)
check("detail description on glass",
      "wallpaperActive ? Color.primary.opacity(0.85) : Color.secondary" in sources)
check("app detail sections haloed", apps.count(".wallpaperReadableText()") >= 3)
check("downloads section titles haloed", ".wallpaperReadableText()" in downloads)
check("updates labels haloed + status row surfaced",
      updates.count(".wallpaperReadableText()") >= 2
      and updates.count(".wallpaperSurface(") >= 3)

# --- Scroll edges + Dock (both appearances) ---
check("scroll edge hiding kept", "scrollEdgeEffectHidden(true, for: [.top, .bottom])" in wall)
for name, src in [("sources", sources), ("apps", apps), ("updates", updates), ("downloads", downloads)]:
    check(f"{name} scroll edges hidden over wallpaper", ".wallpaperScrollEdges()" in src)
check("dock glass unchanged (adapts via forced scheme)",
      ".glassEffect(.regular, in: Capsule())" in root)
check("forms keep grouped rows + backdrop only with wallpaper",
      "scrollContentBackground(.hidden)" in wall and "if wallpaper.image != nil" in wall)

# --- Version pins ---
check("version 1.0.48", "MARKETING_VERSION = 1.0.48;" in pbx)
check("build 52", "CURRENT_PROJECT_VERSION = 52;" in pbx)
check("no stale 1.0.47 pins", "1.0.47;" not in pbx)

print(f"\n{passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
