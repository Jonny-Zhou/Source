#!/usr/bin/env python3
"""fixes_144: update badge clears itself after an update lands (1.0.43).

Jonny 15:39 CST 2026-12-20: after an app finishes updating, the
更新 badge kept showing 更新 1 until a manual refresh. Root
causes: the GitHub update list was a check-time snapshot nothing
revalidated when installed versions changed; post-install rescans
could be dropped while another scan was in flight (or throttled),
and a lagging host manifest could overwrite the optimistic
installed flip with the previous version.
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
store = open(base + "SourceStore.swift").read()
github = open(base + "GitHubUpdates.swift").read()
dispatch = open(base + "Dispatch.swift").read()
downloads = open(base + "DownloadsView.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# Live revalidation against the current installed set
check("isStillUpdate exists", "func isStillUpdate(_ entry: CatalogApp) -> Bool" in store)
check("isStillUpdate uses physical installed version",
      "VersionCompare.isNewer(" in store and "than: installedVersion, installedBuild: installedApp.build" in store)
check("isStillUpdate honors ignore", "ignoredAppKeys.contains(entry.groupKey)" in store)
check("isStillUpdate honors skip", "skippedVersions[entry.groupKey] == best.version" in store)
check("visibleUpdates live-filters source updates",
      "for entry in updates where isStillUpdate(entry) { offer(entry) }" in github)
check("visibleUpdates live-filters github updates",
      "for entry in githubUpdates where isStillUpdate(entry) { offer(entry) }" in github)
check("github check revalidates before publishing",
      ".filter { isStillUpdate($0) }" in github)

# Installed change prunes GitHub list + syncs badge immediately
check("pruneStaleGitHubUpdates exists", "func pruneStaleGitHubUpdates()" in store)
check("installed didSet prunes", "pruneStaleGitHubUpdates()" in store)
check("installed didSet syncs badge after first paint",
      "if firstPaintReady {\n                    IconBadgeSync.sync(count: badgeUpdateCount)" in store)

# Rescan reliability: queued follow-up, forced verification
check("scan queue flag", "private var installedScanQueued = false" in store)
check("mid-scan request queues", "installedScanQueued = true" in store)
check("queued scan runs after publish",
      "if self.installedScanQueued {\n                    self.installedScanQueued = false\n                    self.refreshInstalled(force: true)" in store)
verify_body = store.split("private func verifyInstalledInBackground")[1][:1800]
check("verify uses forced rescans", "refreshInstalled(force: true)" in verify_body)
check("verify confirms newer-or-equal", "if !VersionCompare.isNewer(" in verify_body)
check("LC completion poll forces rescan",
      "store.refreshInstalled(force: true)" in downloads)

# Manifest version-lag bridge
check("version-lag bridge present", "Version-lag bridge" in dispatch)
check("bridge skips guest-scanned bundles", "guestScannedBIDs" in dispatch)
check("bridge window 120s", "now.timeIntervalSince(record.finishedAt) <= 120" in dispatch)

# Regression guards: earlier behavior retained
check("badge count still junk-filtered", "visibleUpdates.filter { $0.junkReason == nil }.count" in store)
check("optimistic flip retained", "verifyInstalledInBackground(bundleID: bundleID)" in store)
check("dock offset 24 kept", ".padding(.bottom, 24)" in open(base + "RootView.swift").read())

check("version 1.0.43", pbx.count("MARKETING_VERSION = 1.0.43;") == 2)
check("build 47", pbx.count("CURRENT_PROJECT_VERSION = 47;") == 2)
check("old version gone", "MARKETING_VERSION = 1.0.42;" not in pbx)
check("old build gone", "CURRENT_PROJECT_VERSION = 46;" not in pbx)

print(f"fixes_144: {passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
