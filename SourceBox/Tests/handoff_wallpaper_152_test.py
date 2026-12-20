#!/usr/bin/env python3
"""handoff_wallpaper_152: background install hand-off + wallpaper text (1.0.52).

Jonny 20:54 CST 2026-12-20: updating an app, switching the box to
the background, and returning showed 「无法打开 zContainer」安装失败.
Root cause: a background download completes while the box is not
active; the hand-off's UIApplication.open(host link) cannot succeed
from the background, and every open-failure path returned .failed.

Fix: open failures now produce DispatchOutcome.deferred. The job
enters DispatchState.deferred (download kept, capsule stays
安装中）, and DispatchCoordinator.retryDeferred re-runs the hand-off
on every foreground return (via checkPendingResults). A Zeus
request already written is re-opened by ID, never duplicated.
Only repeated foreground failures (3) become a real error; hard
failures (bad IPA, no container, staging write failure) still fail
immediately. Jobs ≤1.0.51 failed with a background open are healed
on foreground too.

Jonny 20:56 CST: under a wallpaper, secondary text （更新于/链接/
版本行/已安装） washed out. Per the wallpaper model the photo is
never darkened or covered; the text itself is strengthened:
dual-layer halo, secondary text stepped up to near-primary
semibold, card material one notch stronger. The no-wallpaper
default branch stays byte-identical (secondary = .secondary,
grouped fill, no scheme forcing).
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
dispatch = rd("Dispatch.swift")
engine = rd("DownloadEngine.swift")
downloads = rd("DownloadsView.swift")
wall = rd("Wallpaper.swift")
components = rd("Components.swift")
apps = rd("AppsView.swift")
sources = rd("SourcesView.swift")
updates = rd("UpdatesView.swift")
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# --- Version ---
check("version 1.0.52 x2", pbx.count("MARKETING_VERSION = 1.0.52;") == 2)
check("build 56 x2", pbx.count("CURRENT_PROJECT_VERSION = 56;") == 2)

# --- Deferred outcome exists; open failures no longer hard-fail ---
check("deferred outcome case", "case deferred(message: String, zeusRequestID: UUID?, realBundleID: String?)" in dispatch)
check("no hard 无法打开 failure left", '.failed("无法打开' not in dispatch)
check("deferred message constant", 'static let deferredMessage = "已下载，回到盒子后继续安装"' in dispatch)
check("appIsActive gate", "UIApplication.shared.applicationState == .active" in dispatch)
check("zeus defers on background", dispatch.count("zeusRequestID: requestID, realBundleID: realBundleID ?? bundleID") >= 2)
check("local server defers before start", "guard appIsActive else {\n            return .deferred" in dispatch)
check("lc open skipped when inactive", "install link skipped: app not active" in dispatch)
check("lc liveprocess all-channel defers", "return .deferred(message: Self.deferredMessage, zeusRequestID: nil, realBundleID: realBundleID)" in dispatch)
check("reopen zeus request helper", "func reopenZeusRequest(requestID: UUID) async -> Bool" in dispatch)
check("zeus request pending helper", "func zeusRequestPending(requestID: UUID) -> Bool" in dispatch)
# Hard failures stay hard:
check("verify failure still fails", "return .failed(problem)" in dispatch)
check("no-container still fails", "未检测到 zContainer 或 LiveContainer" in dispatch)
check("classic staging failure still fails", dispatch.count("未能把安装包交给 LiveContainer，请重试") == 1)

# --- Engine state ---
check("DispatchState.deferred", "case deferred" in engine)
check("handoffAttempts field", "var handoffAttempts: Int?" in engine)
check("installingJob includes deferred", engine.count("|| $0.dispatchState == .deferred") == 2)
check("attempt counter", "func noteHandoffAttempt(_ jobID: UUID) -> Int" in engine)
check("attempts reset on waiting/succeeded", "if state == .waitingResult || state == .succeeded" in engine)

# --- Coordinator retry ---
check("deferred handled in catalog dispatch", downloads.count("handleDeferred(job: job, message: message, zeusRequestID: zeusRequestID, downloads: downloads)") == 3)
check("attempt cap 3", "private let maxHandoffAttempts = 3" in downloads)
check("cap converts to failure", "attempts >= maxHandoffAttempts" in downloads)
check("retryDeferred exists", "func retryDeferred(store: SourceStore, downloads: DownloadEngine)" in downloads)
check("retry wired into checkPendingResults", "retryDeferred(store: store, downloads: downloads)\n        var anyPending" in downloads)
check("retry guards active", "guard ContainerBridge.shared.appIsActive else { return }" in downloads)
check("zeus reopen path", "reopenZeusRequest(requestID: requestID)" in downloads)
check("legacy open-failure heal", 'message.hasPrefix("无法打开")' in downloads)
check("cap failure excluded from heal", '!message.contains("点发送安装重试")' in downloads)
check("inFlight guard", "guard !inFlight.contains(job.id) else { return }" in downloads)
check("badge deferred label", 'case .deferred: return ("等待安装", .orange)' in downloads)
check("user dispatch resets attempts", "downloads.resetHandoffAttempts(job.id)\n        await dispatchOnce" in downloads)

# --- Wallpaper text: strengthen text, never cover the photo ---
check("dual-layer halo", "halo.opacity(0.85), radius: 1.5" in wall and "halo.opacity(0.5), radius: 5" in wall)
check("secondary modifier exists", "struct WallpaperSecondaryTextModifier" in wall)
check("secondary inactive = .secondary", "content.foregroundStyle(.secondary)" in wall)
check("secondary active near-primary semibold", "Color.primary.opacity(0.85)" in wall and ".fontWeight(.semibold)" in wall)
check("surface material stepped up", wall.count(".opacity(0.42)") == 1 and wall.count("opacity(0.33)") == 2)
check("app card material stepped up", components.count(".opacity(0.42)") == 1 and components.count("opacity(0.33)") == 2)
check("source card material stepped up", sources.count(".opacity(0.42)") == 1)
check("no wallpaper darkening added", ".preferredColorScheme(" not in wall)
check("default grouped fill intact", "secondarySystemGroupedBackground" in wall and "secondarySystemGroupedBackground" in components)
check("source chip strengthened", components.count(".wallpaperSecondaryText()") == 2)
check("installed capsule wallpaper foreground", "wallpaperActive ? Color.primary.opacity(0.85) : Color.secondary" in components)
check("installed capsule wallpaper fill", "wallpaperActive ? Color.primary.opacity(0.20) : Color.gray.opacity(0.14)" in components)
check("apps version lines strengthened", apps.count(".wallpaperSecondaryText()") == 4)
check("updates version lines strengthened", updates.count(".wallpaperSecondaryText()") == 3)
check("status line opacities raised", "Color.primary.opacity(0.85)" in sources and "Color.primary.opacity(0.65)" not in sources)
check("url line raised", "Color.primary.opacity(0.82)" in sources and "Color.primary.opacity(0.55)" not in sources)
check("status/url semibold under wallpaper", sources.count("weight: wallpaperActive ? .semibold : .regular") == 2)

print(f"{passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
