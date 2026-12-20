#!/usr/bin/env python3
"""fixes_142: GitHub capsule annotation removed + Token create link (1.0.41).

Jonny 08:30 CST 2026-12-20: (1) remove the small annotation text
under the GitHub更新 capsule; (2) on the Token entry page add a
tappable link to create a token, opening the classic token page
https://github.com/settings/tokens/new, noting public-repo checks
need read-only access with no scopes. The 1.0.40 Dock raise and
1.0.39 GitHub/token behavior stay unchanged.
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
updates = open(base + "UpdatesView.swift").read()
root = open(base + "RootView.swift").read()
gh = open(base + "GitHubUpdates.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

toggle = updates.split("struct GitHubUpdateToggle")[1].split("struct GitHubTokenEditor")[0]
editor = updates.split("struct GitHubTokenEditor")[1].split("struct UpdatesView")[0]

# Annotation removed; capsule + token row kept
check("annotation text gone", "自动在 GitHub 检查已安装应用的更新" not in updates)
check("capsule kept", '"GitHub更新"' in toggle)
check("capsule green/gray kept", "Color.green" in toggle and "Color.primary.opacity(0.08)" in toggle)
check("token row kept", "tokenRow" in toggle and "Token 未设置（可选）" in toggle)
check("token clear kept", 'Button("清除")' in toggle)

# Token create link: classic page, tappable, no-scopes note
check("classic token link", 'URL(string: "https://github.com/settings/tokens/new")' in editor)
check("link is tappable Link", "Link(destination:" in editor)
check("link label", '"创建 GitHub Token"' in editor)
check("no fine-grained link", "personal-access-tokens/new" not in editor)
check("no scopes note", "不用勾选任何权限（scopes）" in editor)
check("read-only note", "只需只读访问" in editor)
check("classic note", "Classic Token" in editor)
check("old manual path gone", "Developer settings" not in editor)

# Token editor behavior retained
check("secure field kept", "SecureField" in editor)
check("save kept", "GitHubTokenStore.save(draft)" in editor)
check("clear token kept", "GitHubTokenStore.clear()" in editor)
check("keychain note kept", "只保存在本机钥匙串" in editor)
check("token store keychain kept", "kSecClassGenericPassword" in gh)

# 1.0.40 Dock raise retained
check("dock offset 31 kept", ".padding(.bottom, 31)" in root)
check("dock old offset gone", ".padding(.bottom, 12)" not in root)

check("version 1.0.41", pbx.count("MARKETING_VERSION = 1.0.41;") == 2)
check("build 45", pbx.count("CURRENT_PROJECT_VERSION = 45;") == 2)
check("old version gone", "MARKETING_VERSION = 1.0.40;" not in pbx)
check("old build gone", "CURRENT_PROJECT_VERSION = 44;" not in pbx)

print(f"fixes_142: {passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
