#!/usr/bin/env python3
"""wallpaper_144: custom wallpaper from the home + menu (1.0.44).

Jonny 17:01 CST 2026-12-20: the home top-left + menu gains
设置壁纸 (pick a photo, covers every page) and, once a
wallpaper is set, 恢复默认壁纸 below it. The default is the
current look — system grouped background following light/dark.
The picked photo persists across relaunch; a light scrim plus
slightly translucent cards keep text readable.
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
app = open(base + "SourceBoxApp.swift").read()
root = open(base + "RootView.swift").read()
sources = open(base + "SourcesView.swift").read()
components = open(base + "Components.swift").read()
apps = open(base + "AppsView.swift").read()
updates = open(base + "UpdatesView.swift").read()
link = open(base + "LinkDownload.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# Store: persistence, downscale, clear
check("wallpaper file under SourceBoxState", '"SourceBoxState"' in wall and '"wallpaper.jpg"' in wall)
check("wallpaper loads at init", "UIImage(contentsOfFile: fileURL.path)" in wall)
check("wallpaper downscales before storing", "downscaled(picked, maxDimension: 1800)" in wall)
check("wallpaper writes atomically", "jpeg.write(to: url, options: .atomic)" in wall)
check("wallpaper clear removes file", "removeItem(at: fileURL)" in wall and "image = nil" in wall)

# Backdrop: default = system grouped (light/dark), scrim over photo
check("default backdrop is system grouped", "Color(uiColor: .systemGroupedBackground)" in wall)
check("scrim follows color scheme", "Color.black.opacity(0.45)" in wall and "Color.white.opacity(0.35)" in wall)
check("backdrop ignores safe area", ".ignoresSafeArea()" in wall)
check("form backdrop hides scroll bg", "scrollContentBackground(.hidden)" in wall)

# Wiring
check("app injects wallpaper store", "@StateObject private var wallpaper = WallpaperStore()" in app
      and ".environmentObject(wallpaper)" in app)
check("root uses backdrop", ".background { WallpaperBackdrop() }" in root)
check("root no longer hardcodes grouped bg", ".background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())" not in root)
check("root publishes wallpaperActive", ".environment(\\.wallpaperActive, wallpaper.image != nil)" in root)

# Menu: 设置壁纸 always, 恢复默认壁纸 only when set, below it
menu_at = sources.index('Label("设置壁纸", systemImage: "photo")')
restore_at = sources.index('Label("恢复默认壁纸", systemImage: "arrow.counterclockwise")')
check("restore sits below set-wallpaper", restore_at > menu_at)
check("restore only when wallpaper set", "if wallpaper.image != nil {" in sources[:restore_at])
check("restore clears wallpaper", "wallpaper.clear()" in sources)
check("picker wired", ".photosPicker(isPresented: $showWallpaperPicker, selection: $wallpaperItem, matching: .images)" in sources)
check("picker loads data into store", "item.loadTransferable(type: Data.self)" in sources
      and "wallpaper.setImage(from: data)" in sources)
check("PhotosUI imported", "import PhotosUI" in sources)

# Coverage: pushed detail, app detail sheet, form sheets
check("source detail backdrop", ".wallpaperBackdrop()" in sources)
check("add/edit source form backdrop", sources.count(".wallpaperFormBackdrop()") >= 2)
check("app detail backdrop", ".wallpaperBackdrop()" in apps)
check("token form backdrop", ".wallpaperFormBackdrop()" in updates)
check("link form backdrop", ".wallpaperFormBackdrop()" in link)
check("unlock form backdrop", ".wallpaperFormBackdrop()" in components)

# Cards go translucent only over a wallpaper
check("card fill translucent over wallpaper", ".opacity(wallpaperActive ? 0.86 : 1)" in components)

# Project + version
check("Wallpaper.swift in pbxproj sources", "Wallpaper.swift in Sources" in pbx)
check("version 1.0.44", "MARKETING_VERSION = 1.0.44;" in pbx)
check("build 48", "CURRENT_PROJECT_VERSION = 48;" in pbx)

print(f"{passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
