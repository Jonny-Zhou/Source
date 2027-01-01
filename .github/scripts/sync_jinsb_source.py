#!/usr/bin/env python3
"""Sync the upstream 34306/jinsb latest release into Jonny's AltStore source.

The entry always points at the upstream IPA. No fork is involved.
Run hourly by .github/workflows/sync-jinsb-source.yml; a no-op when current.
"""
import json
import sys
import urllib.request
from copy import deepcopy

APPS_JSON = sys.argv[1] if len(sys.argv) > 1 else "apps.json"
API = "https://api.github.com/repos/34306/jinsb/releases/latest"
ICON = ("https://raw.githubusercontent.com/34306/jinsb/main/"
        "jinsb/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")
DESCRIPTION = (
    "iOS 27.0–27.2.1 插件注入工具（34306/jinsb 原生版）。"
    "必须自签/企业签独立安装并保持 arm64e，不能装进 LC/ZC 容器。"
    "支持内置插件与 JS 插件源。"
)
PERMISSIONS = {
    "entitlements": [],
    "privacy": {
        "NSLocalNetworkUsageDescription":
            "Reads a source of tweaks from a computer on your network."
    },
}


def fetch_latest():
    req = urllib.request.Request(API, headers={
        "Accept": "application/vnd.github+json",
        "User-Agent": "Jonny-Source-jinsb-sync",
    })
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.load(resp)


def main():
    release = fetch_latest()
    version = release["tag_name"].lstrip("v")
    asset = next((a for a in release.get("assets", [])
                  if a["name"].lower().endswith(".ipa")), None)
    if asset is None:
        print("no IPA asset in latest jinsb release", file=sys.stderr)
        return 1
    date = release["published_at"]
    size = asset["size"]
    url = asset["browser_download_url"]
    notes = (release.get("body") or "").strip()
    version_desc = (
        f"更新版本：{version}\n"
        f"更新时间：{date[:10]}\n"
        f"文件大小：{size / 1048576:.1f} MB\n"
        f"上游原生版（34306/jinsb），必须自签独立安装（arm64e），勿装容器内。\n"
        f"仅 iOS 27.0–27.2.1。"
    )
    if notes:
        version_desc += f"\n\n{notes}"

    with open(APPS_JSON, encoding="utf-8") as fh:
        source = json.load(fh)

    version_obj = {
        "version": version,
        "date": date,
        "localizedDescription": version_desc,
        "downloadURL": url,
        "size": size,
        "minOSVersion": "27.0",
        "maxOSVersion": "27.2.1",
        "appPermissions": deepcopy(PERMISSIONS),
    }
    entry = {
        "bundleIdentifier": "com.example.jinsb",
        "developerName": "34306",
        "localizedDescription": DESCRIPTION,
        "tintColor": "#FF2D55",
        "category": "utilities",
        "versions": [deepcopy(version_obj)],
        "name": "jinsb",
        "subtitle": "iOS 27 插件注入",
        "appPermissions": deepcopy(PERMISSIONS),
        "version": version,
        "versionDate": date,
        "versionDescription": version_desc,
        "downloadURL": url,
        "size": size,
        "iconURL": ICON,
        "releaseChannels": [{
            "track": "stable",
            "releases": [deepcopy(version_obj)],
        }],
    }

    apps = source.setdefault("apps", [])
    for i, app in enumerate(apps):
        if app.get("bundleIdentifier") == "com.example.jinsb":
            if app == entry:
                print(f"jinsb {version} already current")
                return 0
            apps[i] = entry
            break
    else:
        apps.append(entry)

    with open(APPS_JSON, "w", encoding="utf-8") as fh:
        json.dump(source, fh, ensure_ascii=False, indent=2)
        fh.write("\n")
    print(f"jinsb synced to {version} ({size} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
