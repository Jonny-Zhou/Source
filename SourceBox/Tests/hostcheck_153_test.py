#!/usr/bin/env python3
"""hostcheck_153: ZC cold-start linkage (1.0.53).

Jonny 21:08 CST 2026-12-20: ZC and the box must work together —
on ZC cold start the box should also run an update check, not
just ZC itself and the Android core, and surface the badge
promptly when updates exist.

Box side:
- `sourcebox://check-updates` is the silent wake entry: no tab
  switch, no error surface; the check runs under a background
  assertion so a background wake can finish the round.
- The host-triggered round revalidates every enabled source
  (conditional requests; no-change = cheap 304s), runs the
  GitHub check (30-minute auto throttle bypassed, rate-limit
  respect kept), waits for the catalog to settle, then
  force-republishes the badge count into Zeus/Badges and the
  check state into Zeus/UpdateChecks for the host icon.
- A full check that finished within 120s (e.g. the box's own
  cold-start round) is reused instead of refetched.
- The box's own cold start now always runs a full conditional
  round (first automatic round of the process); warm
  foreground returns keep the five-minute throttle.
- The snapshot paint publishes its classified badge count
  immediately, so the host icon is right before the first
  rebuild lands.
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
app = rd("SourceBoxApp.swift")
store = rd("SourceStore.swift")
github = rd("GitHubUpdates.swift")
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# --- Version ---
check("version 1.0.53 x2", pbx.count("MARKETING_VERSION = 1.0.53;") == 2)
check("build 57 x2", pbx.count("CURRENT_PROJECT_VERSION = 57;") == 2)

# --- Silent wake entry ---
check("check-updates intercept", 'url.host?.lowercased() == "check-updates"' in app)
check("intercept before link parser", app.index('"check-updates"') < app.index("LinkDownloadParser.parse"))
check("background assertion", 'beginBackgroundTask(\n                withName: "sourcebox.host-update-check"' in app and "var backgroundID = UIBackgroundTaskIdentifier.invalid" in app)
check("background assertion ended", "endBackgroundTask(backgroundID)" in app)
check("wake calls host check", "await store.hostTriggeredUpdateCheck()" in app)
check("wake sets no tab", app.count("pendingTab = .downloads") == 2)

# --- Host-triggered round ---
check("host check entry", "func hostTriggeredUpdateCheck() async" in store)
check("host check coalesces", "if let existing = hostCheckTask" in store)
check("host check awaits auto round", "if let auto = autoRefreshTask { await auto.value }" in store)
check("host check status checking", 'HostUpdateStatusSync.publish(state: "checking", count: badgeUpdateCount)' in store)
check("host check forced round", "await refreshAll(force: true)" in store)
check("host check reuse guard", "Date().timeIntervalSince($0) < 120" in store)
check("host check github", "await hostGitHubCheck()" in store)
check("host check settles catalog", "await waitForCatalogSettle()" in store)
check("host check force badge", "IconBadgeSync.sync(count: count, force: true)" in store)
check("host check status done", 'HostUpdateStatusSync.publish(state: "done", count: count)' in store)
check("settle bounded", "for _ in 0..<80" in store and "!catalogDirty && !rebuildScheduled && rebuildTask == nil && !catalogUpdating" in store)

# --- Cold-start full round ---
check("cold-start flag", "private var didColdStartAutoCheck = false" in store)
check("cold start forces all", "if coldStart { return true }" in store)
check("cold start marks full check", "if coldStart { lastFullCheckAt = Date() }" in store)
check("manual force marks full check", "lastFullCheckAt = Date()" in store)
check("warm throttle kept", "autoRefreshFreshness: TimeInterval = 5 * 60" in store)

# --- Badge + status publishing ---
check("badge sync force param", "static func sync(count: Int, force: Bool = false)" in store)
check("badge force republishes", "let changed = force || count != lastSynced" in store)
check("badge file unchanged", '"com.jonny.sourcebox.json"' in store and '.appending(path: "Badges"' in store)
check("status sync exists", "enum HostUpdateStatusSync" in store)
check("status folder", '.appending(path: "UpdateChecks"' in store)
check("status payload", '"state": state' in store and '"count": count' in store)
check("status zeus-only", "guard let root = ContainerBridge.shared.zeusGroupRoot() else { return }" in store)
check("snapshot paint syncs badge", store.count("IconBadgeSync.sync(count: badgeUpdateCount)") >= 3)

# --- GitHub host check ---
check("host github entry", "func hostGitHubCheck() async" in github)
check("host github respects rate limit", "await performGitHubCheck(force: false)" in github)
check("host github awaits in-flight", "if let existing = githubTask" in github)
check("auto github throttle kept", "Date().timeIntervalSince(last) < 30 * 60" in github)

print(f"{passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
