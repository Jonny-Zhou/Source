#!/usr/bin/env python3
"""fixes_136: install identity = IPA's real bundle ID (1.0.35).

Jonny 06:47 CST 2026-12-20: Palladium/Turrit installs fail
with "Zeus 发送的是 com.tfourj.Palladium，而不是
sb.store.65b425a6bb337b9c。请从 Zeus 重新发送。" The 91Sign
source declares placeholder bundle IDs (sb.store.*); the box
sent the placeholder to Zeus and validated against it, while
the host installs under the IPA's real CFBundleIdentifier.

Fix: dispatch resolves the IPA's own bundle ID and uses it
as the install identity (Zeus request, LC hand-off, staging
name); the source ID stays a catalog key. verifyIPAForDispatch
no longer fails on ID mismatch (self-update stays strict).
A persisted source->real alias map joins catalog lookups to
installed state: scan results expand under source IDs,
installState/classifyUpdates resolve through the map, and
dispatch records key on the real ID.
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
dispatch = open(base + "Dispatch.swift").read()
store = open(base + "SourceStore.swift").read()
downloads = open(base + "DownloadsView.swift").read()
apps = open(base + "AppsView.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# Dispatch resolves and uses the IPA's real bundle ID.
check("dispatch inspects IPA for real BID", "let realBID = IPAInspector.inspect(fileURL)?.bundleIdentifier" in dispatch)
check("install BID prefers real", "let installBID = realBID ?? app.app.bundleIdentifier" in dispatch)
check("zeus request carries install BID", "dispatchViaZeus(fileURL: fileURL, bundleID: installBID" in dispatch)
check("lc hand-off carries install BID", "bundleID: installBID," in dispatch)
check("self-update routes on real BID too", "realBID == SelfUpdate.bundleID" in dispatch)
check("outcome carries real BID", "case sentToZeus(requestID: UUID, realBundleID: String?)" in dispatch)
check("outcome real BID accessor", "var realBundleID: String?" in dispatch)
check("no source-BID zeus overload left", "dispatchViaZeus(fileURL: fileURL, app: app" not in dispatch)

# Verification: mismatch fails only for self-update.
check("verify strict only for self-update", "if expectedBundleID == SelfUpdate.bundleID," in dispatch)
check("no blanket mismatch failure", 'expectedBundleID != "link"' not in dispatch)
check("package integrity checks kept", "安装包损坏（不是有效的 IPA）" in dispatch and "size > 10_240" in dispatch)

# Alias map: storage, helpers, expansion, mirroring.
check("alias storage declared", "private(set) var bidAliases: [String: String] = [:]" in store)
check("alias loaded at init", "loadBIDAliases()" in store)
check("alias persisted", '"bid-aliases.json"' in store and "sourcebox.bidaliases.v1" in store)
check("record alias helper", "func recordBIDAlias(source: String, real: String?)" in store)
check("real BID resolver", "func realBID(forSourceBID source: String) -> String" in store)
check("installed resolver", "func installedApp(forSourceBID source: String) -> InstalledApp?" in store)
check("scan alias expansion", "for (sourceBID, realBID) in self.bidAliases where apps[sourceBID] == nil" in store)
check("record mirrors to source IDs", "for (sourceBID, realBID) in bidAliases where realBID == bundleID" in store)
check("classify resolves aliases", "installed[bidAliases[source] ?? source] ?? installed[source]" in store)
check("installState resolves aliases", "installedApp(forSourceBID: member.app.bundleIdentifier)" in store)
check("installedApp(for:) resolves aliases", "installedApp(forSourceBID: $0.app.bundleIdentifier)" in store)

# Downloads: alias recorded at dispatch and on Zeus result;
# records key on the real ID; completion polls resolve.
check("alias recorded from outcome", "store.recordBIDAlias(source: job.bundleIdentifier, real: outcome.realBundleID)" in downloads)
check("alias recorded from zeus result", "store.recordBIDAlias(source: job.bundleIdentifier, real: result.bundleIdentifier)" in downloads)
check("dispatch installed resolves alias", "installed: store.installedApp(forSourceBID: job.bundleIdentifier)" in downloads)
check("completion poll resolves alias", "guard let installed = store.installedApp(forSourceBID: job.bundleIdentifier)," in downloads)
check("records key on real BID", downloads.count("bundleID: store.realBID(forSourceBID: job.bundleIdentifier)") == 3)
check("no source-keyed records left", "recordDispatch(\n                        bundleID: job.bundleIdentifier," not in downloads)

# Detail page shows the real package name once known.
check("detail shows real BID", "store.realBID(forSourceBID: selected.app.bundleIdentifier)" in apps)

# Version pin.
check("version 1.0.35", "MARKETING_VERSION = 1.0.35;" in pbx)
check("build 39", "CURRENT_PROJECT_VERSION = 39;" in pbx)

print(f"fixes_136: {passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
