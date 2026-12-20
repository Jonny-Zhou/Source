#!/usr/bin/env python3
"""wallpaper_145: wallpaper backdrop inside every tab page (1.0.45).

Jonny 17:15 CST 2026-12-20: after setting a wallpaper it only
flashed during page switches and never showed at rest. Root
cause: the backdrop sat behind the root ZStack, but each tab
page is a NavigationStack composited as one layer for the
crossfade, and that layer paints an opaque background over
anything behind the stack — mid-fade translucency was the
only moment the root backdrop showed through. Fix: every tab
page carries WallpaperBackdrop on its own List/ScrollView
(inside its NavigationStack, like the pushed detail page
already did); the root backdrop stays for dock glass and
safe-area edges. The image also gets an explicit fill frame.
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
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# Backdrop image fills explicitly and stays clipped
check("wallpaper image explicit fill frame",
      ".scaledToFill()" in wall and ".frame(maxWidth: .infinity, maxHeight: .infinity)" in wall)
check("backdrop root expands full-bleed",
      wall.count(".frame(maxWidth: .infinity, maxHeight: .infinity)") >= 2)
check("backdrop still ignores safe area + clipped",
      ".ignoresSafeArea()" in wall and ".clipped()" in wall)
check("default backdrop still system grouped",
      "Color(uiColor: .systemGroupedBackground)" in wall)

# Every tab page carries the backdrop inside its NavigationStack
check("sources list backdrop", ".wallpaperBackdrop()" in sources)
check("sources list bg still hidden",
      ".scrollContentBackground(.hidden)" in sources)
check("apps scroll backdrop", ".wallpaperBackdrop()" in apps)
check("updates scroll backdrop", ".wallpaperBackdrop()" in updates)
check("downloads scroll backdrop", ".wallpaperBackdrop()" in downloads)

# Backdrop sits on the page scroll/list, before nav-bar hiding
for name, text in (("apps", apps), ("updates", updates), ("downloads", downloads)):
    check(f"{name} backdrop on scroll view",
          text.index(".wallpaperBackdrop()") < text.index(".navigationBarHidden(true)"))
check("sources backdrop on list",
      sources.index(".scrollContentBackground(.hidden)") < sources.index(".wallpaperBackdrop()")
      < sources.index(".environment(\\.editMode"))

# Root backdrop retained for dock glass / safe-area edges
check("root backdrop retained", ".background { WallpaperBackdrop() }" in root)
check("root still publishes wallpaperActive",
      ".environment(\\.wallpaperActive, wallpaper.image != nil)" in root)

# Detail + form coverage from 1.0.44 unchanged
check("source detail backdrop kept", sources.count(".wallpaperBackdrop()") >= 3)
check("app detail backdrop kept", ".wallpaperBackdrop()" in apps)
check("token form backdrop kept", ".wallpaperFormBackdrop()" in updates)

# Version
check("version 1.0.45", "MARKETING_VERSION = 1.0.45;" in pbx)
check("build 49", "CURRENT_PROJECT_VERSION = 49;" in pbx)

print(f"{passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
