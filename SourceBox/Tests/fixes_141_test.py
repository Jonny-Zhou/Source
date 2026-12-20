#!/usr/bin/env python3
"""fixes_141: SourceBox Dock raised 19pt (1.0.40).

Jonny 08:25 CST 2026-12-20: the Dock sits too low; raise it by
5mm (about 19pt). The physical-bottom offset moves 12 -> 31pt.
Page bottom clearances move by the same 19pt so the last rows
keep their previous gap above the Dock. Everything else from
1.0.39 stays unchanged.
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
root = open(base + "RootView.swift").read()
apps = open(base + "AppsView.swift").read()
downloads = open(base + "DownloadsView.swift").read()
sources = open(base + "SourcesView.swift").read()
updates = open(base + "UpdatesView.swift").read()
components = open(base + "Components.swift").read()
gh = open(base + "GitHubUpdates.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# Dock offset: 12 -> 31 (exactly +19pt)
check("dock bottom offset 31", ".padding(.bottom, 31)" in root)
check("dock old offset 12 gone", ".padding(.bottom, 12)" not in root)
check("dock raise documented", "raise the dock 19pt" in root)
check("dock still ignores bottom safe area", ".ignoresSafeArea(.container, edges: .bottom)" in root)
check("dock horizontal padding kept", ".padding(.horizontal, 16)" in root)
check("dock glass kept", "GlassEffectContainer(spacing: 6)" in root and ".glassEffect(.regular, in: Capsule())" in root)

# Bottom clearances follow the Dock by the same 19pt
check("apps clearance 97", ".padding(.bottom, 97)" in apps)
check("downloads clearance 97", ".padding(.bottom, 97)" in downloads)
check("updates clearance 97", ".padding(.bottom, 97)" in updates)
check("source detail clearance 97", ".padding(.bottom, 97)" in sources)
check("old clearance 78 gone", all(".padding(.bottom, 78)" not in text for text in (apps, downloads, sources, updates)))
check("sources root clearance 121", ".frame(height: 121)" in sources)
check("sources old clearance 102 gone", ".frame(height: 102)" not in sources)

# 1.0.39 behavior retained
grid = apps.split("struct CatalogGridCell")[1].split("struct CopyToastView")[0]
check("grid source label kept", "SourceChip(text: entry.sourceSummary, tint: entry.bestEntry.sourceTint, compact: true)" in grid)
check("grid height 104 kept", "minHeight: 104" in grid)
check("wide compact capsule kept", components.count(".frame(minWidth: compact ? 80 : 0)") == 3)
check("github capsule kept", "GitHubUpdateToggle" in updates and '"GitHub更新"' in updates)
check("github web releases kept", "releases.atom" in gh and "releases/expanded_assets/" in gh)
check("github token kept", "GitHubTokenStore" in gh and "SecureField" in updates)

check("version 1.0.40", pbx.count("MARKETING_VERSION = 1.0.40;") == 2)
check("build 44", pbx.count("CURRENT_PROJECT_VERSION = 44;") == 2)
check("old version gone", "MARKETING_VERSION = 1.0.39;" not in pbx)
check("old build gone", "CURRENT_PROJECT_VERSION = 43;" not in pbx)

print(f"fixes_141: {passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
