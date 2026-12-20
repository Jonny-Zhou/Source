#!/usr/bin/env python3
"""wallpaper_151: iOS 17 compatibility close-out (1.0.51).

Jonny 18:46 CST 2026-12-20: every self-developed app stays
downward compatible, iOS 17 minimum, newer APIs get fallbacks.
1.0.50 landed the deployment-target drop (26.0 -> 17.0) with
availability fallbacks merged into the update-speed/capsule
release. 1.0.51 stacks the remaining iOS 17 details on top:

(1) Retap at-top detection on iOS 17 (anchor-preference
    fallback for onScrollGeometryChange): the at-top baseline
    was a plain maximum, so rotating to landscape (lower
    resting position) stranded isAtTop=false and pop-to-root
    became unreachable. The baseline is now re-learned after
    every scroll-to-top, and redundant state writes are
    guarded so scroll frames do not churn the page.
(2) The build workflow now fails unless the built bundle's
    MinimumOSVersion reads back exactly 17.0, so the floor
    cannot silently regress.

Every 1.0.50 fallback is re-asserted here, and the wallpaper
invariants from wallpaper_149 (default UI untouched, scheme
follows system, root backdrop) must keep holding: deployment
target changes add availability branches only.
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
workflow = open(os.path.expanduser("~/workspace/SourceBox/.github/workflows/build-sourcebox.yml")).read()

# --- Deployment floor: iOS 17 everywhere ---
check("deployment target 17.0 x2", pbx.count("IPHONEOS_DEPLOYMENT_TARGET = 17.0;") == 2)
check("no 26.0 deployment target in pbxproj", "IPHONEOS_DEPLOYMENT_TARGET = 26.0" not in pbx)
check("workflow deployment target 17.0", "IPHONEOS_DEPLOYMENT_TARGET=17.0" in workflow)
check("no 26.0 deployment target in workflow", "IPHONEOS_DEPLOYMENT_TARGET=26.0" not in workflow)
check("source minOSVersion 17.0", '"minOSVersion": "17.0"' in workflow)
check("workflow MinimumOSVersion gate",
      "Print :MinimumOSVersion" in workflow
      and '[ "$MINOS" = "17.0" ]' in workflow)

# --- Fallback: Liquid Glass (26) -> material ---
check("compatGlass guarded 26",
      "func compatGlass" in components and "if #available(iOS 26.0, *)" in components)
check("compatGlass material fallback",
      "background(.regularMaterial, in: shape)" in components)
check("sources buttons use compatGlass", sources.count(".compatGlass(in:") == 2)
check("no glassEffect left in SourcesView", ".glassEffect(" not in sources)
check("dock glass guarded 26",
      "if #available(iOS 26.0, *)" in root and "GlassEffectContainer" in root
      and ".glassEffect(.regular, in: Capsule())" in root)
check("dock material fallback",
      "background(.regularMaterial, in: Capsule())" in root)
check("dock pill glass guarded 26",
      ".glassEffectID(\"dockSelection\", in: dockNamespace)" in root
      and ".glassEffectTransition(.matchedGeometry)" in root)
check("dock pill matched-geometry fallback",
      ".matchedGeometryEffect(id: \"dockSelection\", in: dockNamespace)" in root)

# --- Fallback: scroll edge effect (26) -> skip below 26 ---
check("scroll edge hidden guarded 26",
      "if #available(iOS 26.0, *)" in wall
      and "content.scrollEdgeEffectHidden(true, for: [.top, .bottom])" in wall)

# --- Fallback: navigation container background (18) -> backdrop on 17 ---
check("container background guarded 18",
      "if #available(iOS 18.0, *)" in wall
      and "content.containerBackground(Color.clear, for: .navigation)" in wall)
check("iOS17 wallpaper fallback paints backdrop",
      "content.background { WallpaperBackdrop() }" in wall)
check("transparent navigation gated on wallpaperActive",
      "struct WallpaperTransparentNavigationModifier: ViewModifier {\n    @Environment(\\.wallpaperActive) private var wallpaperActive\n\n    func body(content: Content) -> some View {\n        if wallpaperActive {" in wall)
check("sources tab transparent", sources.count(".wallpaperTransparentNavigation()") >= 2)
check("apps tab transparent", apps.count(".wallpaperTransparentNavigation()") >= 1)
check("updates tab transparent", updates.count(".wallpaperTransparentNavigation()") == 1)
check("downloads tab transparent", downloads.count(".wallpaperTransparentNavigation()") == 1)

# --- Fallback: toolbar shared glass background (26) -> omit below 26 ---
check("shared toolbar background guarded 26",
      "SourceDetailToolbarModifier" in components
      and "sharedBackgroundVisibility" in components
      and "sharedBackgroundVisibility" not in sources
      and ".sourceDetailToolbar()" in sources)

# --- Fallback: scroll geometry (18) -> anchor preference on 17 ---
check("retap geometry guarded 18",
      "if #available(iOS 18.0, *)" in root and "onScrollGeometryChange" in root)
check("retap iOS17 preference fallback",
      "onPreferenceChange(ScrollTopPreferenceKey.self)" in root
      and "ScrollTopPreferenceKey" in root
      and ".coordinateSpace(name: TabScrollAnchor.scrollSpace)" in root)
check("retap baseline re-learned after scroll-to-top",
      "topBaseline = 0" in root)
check("retap state writes guarded",
      "if baseline != topBaseline" in root and "if atTop != isAtTop" in root)
check("top anchor reports position",
      "geo.frame(in: .named(TabScrollAnchor.scrollSpace)).minY" in root)

# --- Wallpaper invariants from 1.0.49 (default UI untouched) ---
check("no preferredColorScheme call", ".preferredColorScheme(" not in app)
check("no luminance measurement", "measuredLuminance" not in wall and "isBright" not in wall)
check("root backdrop still single root layer",
      "ZStack {\n                WallpaperBackdrop()\n                RootView(pendingTab: $pendingTab)" in app)
check("backdrop ignores safe area (reaches status bar)",
      ".ignoresSafeArea()" in wall and "GeometryReader" in wall)
check("no-wallpaper backdrop is system grouped background",
      "Color(uiColor: .systemGroupedBackground)" in wall)
check("surface no-wallpaper branch original",
      "shape.fill(Color(uiColor: .secondarySystemGroupedBackground))" in wall)
check("surface glass follows system scheme",
      "colorScheme == .dark" in wall and "Color.black.opacity(0.26)" in wall and "Color.white.opacity(0.26)" in wall)
check("form backdrop only in wallpaper mode",
      "if wallpaper.image != nil {" in wall and ".scrollContentBackground(.hidden)" in wall)
check("sources list background hidden", ".scrollContentBackground(.hidden)" in sources)
check("wallpaper modifiers stay gated", wall.count("if wallpaperActive") >= 3)

# --- Version pins ---
check("version 1.0.51", pbx.count("MARKETING_VERSION = 1.0.51;") == 2)
check("build 55", pbx.count("CURRENT_PROJECT_VERSION = 55;") == 2)

print(f"{passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
