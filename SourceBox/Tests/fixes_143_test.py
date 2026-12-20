#!/usr/bin/env python3
"""fixes_143: Dock lowered 2mm (1.0.42).

Jonny 08:40 CST 2026-12-20: from the 1.0.41 position, move the
SourceBox Dock down 2mm. The bottom offset goes 31pt -> 24pt;
everything else from 1.0.41 stays unchanged.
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
root = open(base + "RootView.swift").read()
updates = open(base + "UpdatesView.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# Dock offset: exactly the 1.0.42 value, old values gone
check("dock offset 24", ".padding(.bottom, 24)" in root)
check("dock offset 31 gone", ".padding(.bottom, 31)" not in root)
check("dock offset 12 gone", ".padding(.bottom, 12)" not in root)
check("dock comment updated", "1.0.42: lower the dock 7pt (about 2mm)" in root)
check("dock still ignores bottom safe area", ".ignoresSafeArea(.container, edges: .bottom)" in root)
check("dock horizontal padding kept", ".padding(.horizontal, 16)" in root)

# 1.0.41 behavior retained
check("github annotation still gone", "自动在 GitHub 检查已安装应用的更新" not in updates)
check("token create link kept", 'URL(string: "https://github.com/settings/tokens/new")' in updates)
check("token link label kept", '"创建 GitHub Token"' in updates)

check("version 1.0.42", pbx.count("MARKETING_VERSION = 1.0.42;") == 2)
check("build 46", pbx.count("CURRENT_PROJECT_VERSION = 46;") == 2)
check("old version gone", "MARKETING_VERSION = 1.0.41;" not in pbx)
check("old build gone", "CURRENT_PROJECT_VERSION = 45;" not in pbx)

print(f"fixes_143: {passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
