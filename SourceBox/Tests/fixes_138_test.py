#!/usr/bin/env python3
"""fixes_138: 已忽略 section follows the display mode (1.0.37).

Jonny 07:32 CST 2026-12-20: with 列表 (grid) mode selected, the
已忽略 section still rendered banner rows. The section now
branches on the same layout setting as 更新/已是最新： banner rows
in banner mode, two-column grid cells in grid mode, with the
same 恢复 action.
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
updates = open(base + "UpdatesView.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

ignored_section = updates.split("已忽略（")[0].rsplit("DisclosureGroup", 1)[-1]
check("ignored branches on layout", "if layout == .banner" in ignored_section)
check("ignored banner rows kept", "ignoredRow(entry)" in ignored_section)
check("ignored grid cells", "ignoredCell(entry)" in ignored_section)
check("ignored grid columns", ignored_section.count("GridItem(.flexible(), spacing: 10)") == 2)
check("ignored cell defined", "private func ignoredCell(_ entry: CatalogApp)" in updates)
check("ignored cell restore action", updates.count('Button("恢复")') == 2)
check("ignored cell reason", updates.count('? "已忽略此应用"') == 2)
check("version 1.0.37", "MARKETING_VERSION = 1.0.37;" in pbx)
check("build 41", "CURRENT_PROJECT_VERSION = 41;" in pbx)

print(f"fixes_138: {passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
