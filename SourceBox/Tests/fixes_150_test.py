#!/usr/bin/env python3
"""fixes_150: update-check speed + unified state capsule + iOS 17 compat (1.0.50).

Jonny 18:45 CST 2026-12-20:
(1) Update checks got noticeably slower — "进来得等着，要好一会儿
才能检查出更新". Causes: (a) GitHub-hosted sources tried the
direct route first and raw.githubusercontent.com stalls until its
30s timeout on CN networks before a mirror even starts (sequential
candidate chain); (b) refresh targets ran in records order, so a
fast source queued behind two slow multi-MB stores. Fix: race all
candidate routes concurrently (first success wins, losers
cancelled; direct keeps ETag validators, 304 wins like 2xx; 4xx
still fails fast) and order targets quick-first (small non-store
payloads before big stores), concurrency stays 3. Cached catalog
keeps painting meanwhile (unchanged).
(2) The install progress capsule grew much longer than the other
state capsules ("一下变得很长"): idle titles sized to text
(~62pt) while progress capsules ran 118-122pt. Fix: one fixed
capsule size per mode (104x30 / 92x26 compact) for every state —
idle, locked, failed, queued, preparing, downloading, paused,
installing — progress fills inside it, size never changes.
Progress labels use Format.speedShort so "100% · 54.0M/s" fits.

Jonny 18:46 CST: every self-developed app stays downward
compatible, iOS 17 minimum. Deployment target 26.0 -> 17.0
(pbxproj + workflow + source minOSVersion). Newer APIs get
availability fallbacks: Liquid Glass (26) -> material surfaces,
scroll edge effect (26) -> no-op, navigation container
background (18) -> scroll-content backdrop on 17,
onScrollGeometryChange (18) -> anchor-preference tracking.
The no-wallpaper default UI (device-confirmed OK) is untouched:
every wallpaper change stays gated on wallpaperActive.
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
store = rd("SourceStore.swift")
components = rd("Components.swift")
models = rd("Models.swift")
root = rd("RootView.swift")
sources = rd("SourcesView.swift")
wall = rd("Wallpaper.swift")
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()
workflow = open(os.path.expanduser("~/workspace/SourceBox/.github/workflows/build-sourcebox.yml")).read()

# --- (1) Update-check speed: candidate racing ---
check("raceCandidates exists", "func raceCandidates(" in store)
check("race uses task group over candidates",
      "withThrowingTaskGroup(of: (URL, Result<(Data, HTTPURLResponse), Error>).self)" in store)
check("first success cancels losers",
      "group.cancelAll()" in store and "case .success(let value):" in store)
check("sequential candidate loop removed",
      "for candidate in candidateURLs(for: url)" not in store)
check("validators only on direct route",
      "candidate == direct, payloads[record.id] != nil" in store)
check("304 returns as notModified",
      "if http.statusCode == 304" in store and "return (nil, record.etag, record.lastModified, true)" in store)
check("4xx fails fast without retry",
      "raceError.hasClientError || attempt == 2" in store)
check("attempt log survives race",
      "attemptLog += raceError.attempts" in store)
check("cancellation propagates",
      "Self.isCancellation(error), Task.isCancelled" in store)
check("retry backoff kept", "attempt == 1 ? 2 : 5" in store)

# --- (1b) Quick-first target ordering, concurrency 3 kept ---
check("targets sorted quick-first",
      "let ordered = targets.sorted" in store and "isStoreSource(a) || (a.lastBytes ?? 0) > 2_000_000" in store)
check("ordered iterator used", "var iterator = ordered.makeIterator()" in store)
check("concurrency still 3", "min(3, targets.count)" in store)

# --- (2) Unified capsule size ---
check("capsuleWidth fixed", "private var capsuleWidth: CGFloat { compact ? 92 : 104 }" in components)
check("no oversized progress widths left",
      "width: compact ? 104 : 118" not in components
      and "width: compact ? 104 : 122" not in components
      and "width: clamped > 0" not in components)
pill = components.split("struct StatePillButton")[1].split("struct ProgressCapsuleView")[0]
check("all progress capsules use capsuleWidth",
      pill.count("width: capsuleWidth") >= 5 and "width: compact ?" not in pill)
check("idle capsule fixed frame",
      ".frame(width: capsuleWidth, height: capsuleHeight)" in pill)
check("no minWidth sizing left in pill", "minWidth: compact ? 80" not in pill)
check("progress font size passed", "fontSize: progressFontSize" in pill)
check("speedShort used in capsule", "Format.speedShort(speed)" in pill)
check("speedShort defined", "static func speedShort(" in models)
check("ProgressCapsuleView fontSize param",
      "var fontSize: CGFloat = 12" in components and ".font(.system(size: fontSize, weight: .bold))" in components)
check("install fill unchanged",
      "0.92 * (1 - exp(-max(0, elapsed) / 7))" in components)

# --- (3) iOS 17 compatibility ---
check("deployment target 17.0 x2", pbx.count("IPHONEOS_DEPLOYMENT_TARGET = 17.0;") == 2)
check("no 26.0 deployment target left", "IPHONEOS_DEPLOYMENT_TARGET = 26.0" not in pbx)
check("workflow deployment target 17.0", "IPHONEOS_DEPLOYMENT_TARGET=17.0" in workflow)
check("source minOSVersion 17.0", '"minOSVersion": "17.0"' in workflow)
check("compatGlass defined with 26 guard",
      "func compatGlass" in components and "if #available(iOS 26.0, *)" in components)
check("material fallback for glass",
      "background(.regularMaterial, in: shape)" in components)
check("sources buttons use compatGlass", sources.count(".compatGlass(in:") == 2)
check("no unguarded glassEffect in sources", ".glassEffect(" not in sources)
check("dock glass guarded", "if #available(iOS 26.0, *)" in root and "GlassEffectContainer" in root)
check("dock material fallback", "background(.regularMaterial, in: Capsule())" in root)
check("dock pill matched geometry fallback",
      ".matchedGeometryEffect(id: \"dockSelection\", in: dockNamespace)" in root)
check("scroll edge guarded 26",
      "if #available(iOS 26.0, *)" in wall and "scrollEdgeEffectHidden" in wall)
check("container background guarded 18",
      "if #available(iOS 18.0, *)" in wall and "containerBackground(Color.clear, for: .navigation)" in wall)
check("iOS17 wallpaper fallback paints backdrop",
      "content.background { WallpaperBackdrop() }" in wall)
check("shared toolbar background guarded 26",
      "sharedBackgroundVisibility" in components and "SourceDetailToolbarModifier" in components
      and "sharedBackgroundVisibility" not in sources and ".sourceDetailToolbar()" in sources)
check("retap geometry guarded 18",
      "if #available(iOS 18.0, *)" in root and "onScrollGeometryChange" in root)
check("retap iOS17 preference fallback",
      "onPreferenceChange(ScrollTopPreferenceKey.self)" in root and "topBaseline" in root)
check("wallpaper changes stay gated",
      wall.count("if wallpaperActive") >= 3)

# --- Version pins ---
check("version 1.0.50", pbx.count("MARKETING_VERSION = 1.0.50;") == 2)
check("build 54", pbx.count("CURRENT_PROJECT_VERSION = 54;") == 2)

print(f"{passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
