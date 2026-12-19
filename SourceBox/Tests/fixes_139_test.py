#!/usr/bin/env python3
"""fixes_139: compact aligned grid cards, list mode only (1.0.38).

Jonny 07:32/07:47 CST 2026-12-20: cards too big; new layout for
列表 (grid) mode only — icon left, status ring centered under the
icon, right column name -> version·size -> button on one left
edge, fixed line heights, button pinned to a shared baseline,
104pt card height. 横幅 (banner) cards unchanged.
"""
import os

passed = failed = 0
def check(name, cond):
    global passed, failed
    if cond: passed += 1
    else:
        failed += 1
        print("FAIL:", name)

base = os.path.expanduser("~/workspace/SourceBox/SourceBox/")
apps = open(base + "AppsView.swift").read()
updates = open(base + "UpdatesView.swift").read()
components = open(base + "Components.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

grid = apps.split("struct CatalogGridCell")[1].split("struct CopyToastView")[0]
row = apps.split("struct CatalogRow")[1].split("struct CatalogGridCell")[0]

# Grid cell: new compact aligned layout
check("grid hstack top", "HStack(alignment: .top, spacing: 10)" in grid)
check("grid icon 56", "size: 56, cornerRadius: 13" in grid)
check("grid ring under icon", "StatusRingView(state: store.installState(for: entry, downloads: downloads))" in grid)
check("grid ring centered width 56", ".frame(width: 56)" in grid)
check("grid name fixed height", "minHeight: 19, alignment: .leading" in grid)
check("grid version fixed height", "minHeight: 14, alignment: .leading" in grid)
check("grid button bottom pinned", "Spacer(minLength: 6)" in grid and ".frame(height: 30, alignment: .leading)" in grid)
check("grid compact button", "EntryActionButton(entry: entry, compact: true)" in grid)
check("grid height 104", "minHeight: 104" in grid)
check("grid old 158 gone", "minHeight: 158" not in grid)
check("grid no source chip", "SourceChip" not in grid)
check("grid tap detail kept", ".onTapGesture { showDetail = true }" in grid)
check("grid menu kept", "AppCardMenu(entry: entry" in grid)

# Banner row unchanged
check("banner row icon 56", "size: 56, cornerRadius: 14" in row)
check("banner row source chip kept", "SourceChip(text: entry.sourceSummary" in row)
check("banner row no ring", "StatusRingView" not in row)
check("banner row plain button", "EntryActionButton(entry: entry)" in row and "compact: true" not in row)

# Status ring states
check("ring defined", "struct StatusRingView: View" in components)
for token in ['"arrow.down"', '"arrow.up"', '"checkmark"', '"exclamationmark"', '"lock.fill"', "progressArc"]:
    check(f"ring {token}", token in components)

# Compact pill sizing
check("pill compact flag", "var compact: Bool = false" in components)
check("pill compact capsule height", "capsuleHeight: CGFloat { compact ? 26 : 30 }" in components)
check("pill compact download width", "compact ? 100 : 122" in components)

# Updates grid cells aligned the same way; banner twins untouched
ucell = updates.split("private func updateCell")[1]
check("update cell ring", "StatusRingView" in ucell)
check("update cell height 104", "minHeight: 104" in ucell)
check("update cell compact", "compact: true" in ucell)
check("update cell ignore menu kept", "ignoreMenu(entry)" in ucell)
urow = updates.split("private func updateRow")[1].split("private func updateCell")[0]
check("update row no ring", "StatusRingView" not in urow)
check("update row chip kept", "SourceChip(text: best.sourceName" in urow)
icell = updates.split("private func ignoredCell")[1].split("private func ignoreMenu")[0]
check("ignored cell ring", "StatusRingView" in icell)
check("ignored cell height 104", "minHeight: 104" in icell)
check("ignored cell restore kept", 'Button("恢复")' in icell)
irow = updates.split("private func ignoredRow")[1].split("private func ignoredCell")[0]
check("ignored row no ring", "StatusRingView" not in irow)

# GitHub capsule untouched
check("github capsule kept", "GitHubUpdateToggle" in updates and '"GitHub更新"' in updates)

check("version 1.0.38", "MARKETING_VERSION = 1.0.38;" in pbx)
check("build 42", "CURRENT_PROJECT_VERSION = 42;" in pbx)

print(f"fixes_139: {passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
