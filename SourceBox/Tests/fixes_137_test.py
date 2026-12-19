#!/usr/bin/env python3
"""fixes_137: GitHub update checking + app card refresh (1.0.36).

Jonny 07:21-07:26 CST 2026-12-20: the box should read the
container-installed apps, match them to GitHub repositories by
itself, and check updates there. The switch lives on the 更新
page's top-left, aligned with the right-side layout button: a
"GitHub更新" capsule, green when enabled and gray when disabled,
with a small annotation. Matches are only trusted after the
release IPA's real CFBundleIdentifier is read (remote range ZIP
inspection) and equals the installed bundle ID. Confirmed
BID -> repo matches are cached; rate limits stop the round;
disabled means zero GitHub traffic.

Also (07:26 CST): app cards refreshed — shared card surface,
icon/name/version/source hierarchy with a source chip, menus
unchanged.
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
gh = open(base + "GitHubUpdates.swift").read()
store = open(base + "SourceStore.swift").read()
updates = open(base + "UpdatesView.swift").read()
apps = open(base + "AppsView.swift").read()
components = open(base + "Components.swift").read()
models = open(base + "Models.swift").read()
downloads = open(base + "DownloadsView.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# Toggle: placement, colors, annotation, persistence.
check("toggle capsule label", 'Text("GitHub更新")' in updates)
check("toggle green when enabled", 'store.githubUpdatesEnabled ? Color.green : Color.primary.opacity(0.08)' in updates)
check("toggle annotation", 'Text("自动在 GitHub 检查已安装应用的更新")' in updates)
check("toggle in header leading", 'PageHeader(title: "更新", leading: {' in updates and 'GitHubUpdateToggle()' in updates)
check("header leading support", 'struct PageHeader<Leading: View, Trailing: View>' in components)
check("toggle persisted", 'UserDefaults.standard.set(githubUpdatesEnabled, forKey: Self.githubEnabledKey)' in store)
check("toggle key", '"sourcebox.githubUpdatesEnabled.v1"' in gh)
check("toggle loaded at init", 'loadGitHubState()' in store)
check("disabled stops traffic", 'func stopGitHubCheck()' in gh and 'githubTask?.cancel()' in gh)
check("enabled starts check", 'startGitHubCheck(force: false)' in store)

# Scanning + matching + confirmation.
check("scans installed apps", 'for app in installed.values' in gh)
check("skips own bundle", 'app.bundleIdentifier != Self.ownBundleID' in gh)
check("catalog repo hints", 'catalogGitHubHints()' in gh and 'repoRef(fromDownloadURL' in gh)
check("search by name", 'in:name' in gh)
check("search by bundle id", 'queries.append(app.bundleIdentifier)' in gh)
check("candidate score gate", 'if score >= 20' in gh)
check("top candidates capped", 'candidates.prefix(3)' in gh)
check("remote IPA inspection", 'RemoteIPAInspector.inspect(assetURL)' in gh)
check("range requests", '"bytes=\\(start)-\\(end)"' in gh and 'http.statusCode == 206' in gh)
check("exact BID confirmation", 'info.bundleIdentifier == app.bundleIdentifier' in gh)
check("no update without confirmation", 'guard let info, info.bundleIdentifier == app.bundleIdentifier else { continue }' in gh)
check("version from IPA first", 'let version = info.version ?? Self.versionFromTag(release.tagName)' in gh)
check("version compare gate", 'VersionCompare.isNewer(version: found.version, build: found.build, than: installedVersion, installedBuild: app.build)' in gh)

# Caching + rate limits.
check("match cache", 'githubCache.matches[bid] = candidate.repo' in gh)
check("match cache hit path", 'if let repo = githubCache.matches[bid]' in gh)
check("negative cache", 'githubCache.negatives[bid] = Date()' in gh)
check("release etag", 'client.get(url, etag: githubCache.releases[cacheKey]?.etag)' in gh)
check("304 reuse", 'response.status == 304' in gh)
check("rate limit stop", 'GitHubAPIError.rateLimited' in gh and 'rateLimitedUntil' in gh)
check("search throttle", 'Task.sleep(for: .milliseconds(400))' in gh)
check("cache persisted", '"github-updates.json"' in gh)

# Surfacing + install path reuse.
check("github source id", 'static let githubSourceID' in gh)
check("marked github source", 'sourceName: "GitHub · \\(found.repo.fullName)"' in gh)
check("github badge on row", 'Text("GitHub")' in updates and 'store.isGitHubEntry(entry)' in updates)
check("merged visible updates", 'var visibleUpdates' in gh and 'store.visibleUpdates' in updates)
check("dedupe by installed BID", 'installedApp(for: entry)?.bundleIdentifier' in gh)
check("install via existing enqueue", 'downloads.enqueue(app: target, version: latest)' in updates)
check("badge counts github", 'visibleUpdates.filter { $0.junkReason == nil }.count' in store)
check("pull refresh forces github", 'store.startGitHubCheck(force: true)' in updates)
check("ignore respected", 'ignoredAppKeys.contains(groupKey)' in gh and 'skippedVersions[groupKey]' in gh)
check("synthesized AltApp init", 'Direct construction for synthesized entries' in models)

# Card refresh.
check("shared card style", 'struct AppCardStyle' in components and 'func appCardStyle' in components)
check("source chip", 'struct SourceChip' in components)
check("row uses card style", apps.count('.appCardStyle()') >= 2)
check("row hierarchy", 'Text(versionLine)' in apps and 'SourceChip(text: entry.sourceSummary' in apps)
check("grid min height", 'minHeight: 158' in apps)
check("update rows card style", updates.count('.appCardStyle()') >= 2)
check("download cards card style", downloads.count('.appCardStyle') >= 6)
check("card menu intact", 'Label("打开应用", systemImage: "arrow.up.forward.app")' in apps
      and 'Label("复制链接", systemImage: "doc.on.doc")' in apps
      and 'Label("卸载应用", systemImage: "trash")' in apps)
check("card menu used by row+grid", apps.count('AppCardMenu(entry: entry') == 2)

# Project + version.
check("github file in target", pbx.count('GitHubUpdates.swift') >= 6)
check("version 1.0.36", 'MARKETING_VERSION = 1.0.36;' in pbx)
check("build 40", 'CURRENT_PROJECT_VERSION = 40;' in pbx)

print(f"fixes_137: {passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
