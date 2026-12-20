#!/usr/bin/env python3
"""fixes_140: grid card source label + wider capsule + GitHub
rate-limit fix + token field (1.0.39).

Jonny 08:14 CST 2026-12-20 (screenshot 30037BA3): in list/grid
mode cards — (1) install capsule slightly wider/longer;
(2) source label （源标签） under the version·size line:
name -> version·size -> source -> button. Alignment rules from
1.0.38 kept (fixed line heights, bottom-pinned button, 104pt
card height, ring centered under icon). Banner cards unchanged.

Jonny 08:15 CST (screenshot A4B3DCD1): GitHub 请求受限 on first
scan. Confirmed matches check releases via github.com web
endpoints (releases.atom + expanded_assets), api.github.com
only for budgeted, spaced search of unmatched apps spread
across launches; negatives cache 14 days. Jonny 08:17 CST:
optional GitHub Token field by the capsule, Keychain-only,
masked state + clear, Authorization on API calls only.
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
gh = open(base + "GitHubUpdates.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

grid = apps.split("struct CatalogGridCell")[1].split("struct CopyToastView")[0]
row = apps.split("struct CatalogRow")[1].split("struct CatalogGridCell")[0]

# Grid cell: source label under version·size, above button
check("grid source label", "SourceChip(text: entry.sourceSummary, tint: entry.bestEntry.sourceTint, compact: true)" in grid)
check("grid source fixed height", "minHeight: 13, alignment: .leading" in grid)
vi = grid.index("Text(versionLine)")
si = grid.index("SourceChip(text: entry.sourceSummary")
bi = grid.index("EntryActionButton(entry: entry, compact: true)")
check("grid order version<source<button", vi < si < bi)

# 1.0.38 alignment rules kept
check("grid ring centered width 56", ".frame(width: 56)" in grid)
check("grid name fixed height", "minHeight: 19, alignment: .leading" in grid)
check("grid version fixed height", "minHeight: 14, alignment: .leading" in grid)
check("grid button bottom pinned", "Spacer(minLength: 6)" in grid and ".frame(height: 30, alignment: .leading)" in grid)
check("grid height 104", "minHeight: 104" in grid)
check("grid tap detail kept", ".onTapGesture { showDetail = true }" in grid)
check("grid menu kept", "AppCardMenu(entry: entry" in grid)

# Banner row unchanged (full chip, plain button, no ring)
check("banner row full chip kept", "SourceChip(text: entry.sourceSummary, tint: entry.bestEntry.sourceTint)" in row)
check("banner row no compact chip", "compact: true" not in row)
check("banner row no ring", "StatusRingView" not in row)

# Compact source chip: slim label row, banner chip untouched
check("chip compact flag", "var compact: Bool = false" in components)
check("chip compact dot 5", ".frame(width: 5, height: 5)" in components)
check("chip full capsule kept", ".background(Color.primary.opacity(0.06), in: Capsule())" in components)

# Wider compact install capsule
check("pill compact min width 80", components.count(".frame(minWidth: compact ? 80 : 0)") == 3)
check("pill compact padding 17", ".padding(.horizontal, compact ? 17 : 16)" in components)
check("pill compact progress 104", "compact ? 104 : 122" in components)
check("pill compact progress 76", "compact ? 76 : 76" in components)
check("pill old 64 gone", "compact ? 64" not in components)
check("pill old 100 gone", "compact ? 100" not in components)
check("pill compact capsule height kept", "capsuleHeight: CGFloat { compact ? 26 : 30 }" in components)

# Updates grid cells: source label + alignment kept; banner twins untouched
ucell = updates.split("private func updateCell")[1]
check("update cell source label", "SourceChip(text: best.sourceName, tint: best.sourceTint, compact: true)" in ucell)
check("update cell github badge on source row", '"GitHub"' in ucell and 'size: 9, weight: .bold' in ucell)
check("update cell version line no github suffix", '" · GitHub"' not in ucell)
check("update cell height 104", "minHeight: 104" in ucell)
check("update cell compact", "compact: true" in ucell)
check("update cell ignore menu kept", "ignoreMenu(entry)" in ucell)
urow = updates.split("private func updateRow")[1].split("private func updateCell")[0]
check("update row full chip kept", "SourceChip(text: best.sourceName, tint: best.sourceTint)" in urow)
check("update row no ring", "StatusRingView" not in urow)
icell = updates.split("private func ignoredCell")[1].split("private func ignoreMenu")[0]
check("ignored cell source label", "SourceChip(text: best.sourceName, tint: best.sourceTint, compact: true)" in icell)
check("ignored cell height 104", "minHeight: 104" in icell)
check("ignored cell restore widened", ".frame(minWidth: 80)" in icell)
irow = updates.split("private func ignoredRow")[1].split("private func ignoredCell")[0]
check("ignored row no ring", "StatusRingView" not in irow)

# GitHub capsule untouched
check("github capsule kept", "GitHubUpdateToggle" in updates and '"GitHub更新"' in updates)

# GitHub rate-limit fix: web endpoints for confirmed matches
check("atom endpoint", "releases.atom" in gh)
check("expanded assets endpoint", "releases/expanded_assets/" in gh)
check("atom etag conditional", "atomETags" in gh and "If-None-Match" in gh)
check("web outcome enum", "enum WebReleaseOutcome" in gh)
check("api fallback capped", "apiFallbacksLeft" in gh)
check("found carries tag", "var tag: String?" in gh)
check("inspection carries size", "var size: Int64?" in gh)

# Search: budgeted, spaced, spread across launches, long negatives
check("search attempts tracked", "searchAttempts" in gh)
check("search spacing 7s token-free", "GitHubTokenStore.hasToken ? 2 : 7" in gh)
check("search budget token-free", "force ? 10 : 6" in gh)
check("search budget with token", "force ? 30 : 20" in gh)
check("apps per round capped", "force ? 5 : 3" in gh)
check("negative cache 14d", "14 * 24 * 3600" in gh)
check("negative cache 3d gone", "3 * 24 * 3600" not in gh)
check("attempt spacing 6h", "6 * 3600" in gh)
check("phase split", "githubUpdateFromKnownRepos" in gh and "githubUpdateFromSearch" in gh)
check("bid query only when needed", "if index > 0, !scored.isEmpty { break }" in gh)
check("deferred status", "下次继续" in gh)
check("cache tolerant decode", "decodeIfPresent" in gh)

# Token: Keychain-only, API header only, masked UI, never logged
check("token store keychain", "kSecClassGenericPassword" in gh and "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly" in gh)
check("token bearer header", '"Bearer \\(token)"' in gh)
check("token only in api client", gh.count("Authorization") == 2)  # header set + doc comment
check("unauthorized error", "case unauthorized" in gh and "http.statusCode == 401" in gh)
check("token invalid status", "GitHub Token 无效" in gh)
check("token row masked", "Token 已设置" in updates and "Token 未设置（可选）" in updates)
check("token clear button", 'Button("清除")' in updates)
check("token editor secure field", "SecureField" in updates and "GitHubTokenEditor" in updates)
check("token never printed", "print(" not in gh.split("GitHubTokenStore")[1].split("struct GitHubClient")[0])

check("version 1.0.39", "MARKETING_VERSION = 1.0.39;" in pbx)
check("build 43", "CURRENT_PROJECT_VERSION = 43;" in pbx)

print(f"fixes_140: {passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
