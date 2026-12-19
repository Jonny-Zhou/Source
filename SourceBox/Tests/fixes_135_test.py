#!/usr/bin/env python3
"""fixes_135: start downloading immediately (1.0.34).

Jonny 23:56 CST: the speed-test-first startup makes him wait
before any byte moves. The engine probed every mirror
candidate concurrently and waited for ALL of them before
planning segments and starting workers.

Fix: probe the direct route alone; when it answers usable,
plan and start workers immediately (speed comes from the
existing ramp: connections added while downloading, slow
ones stall-dropped, chunk resume). Mirrors are probed only
when the direct route fails, and mid-download rotation still
probe-gates each mirror before switching. The probe's HEAD
leg is skipped when the Range leg already settled length
and range support. UI copy: 测速中 -> 连接中.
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
engine = open(base + "DownloadEngine.swift").read()
models = open(base + "Models.swift").read()
components = open(base + "Components.swift").read()
downloads = open(base + "DownloadsView.swift").read()
pbx = open(os.path.expanduser("~/workspace/SourceBox/SourceBox.xcodeproj/project.pbxproj")).read()

# Direct-first probing: candidate 0 probed alone, usable -> start.
check("direct probed alone", "let direct = await probeOne(candidates[0], index: 0)" in engine)
check("direct usable starts immediately", "if let direct, direct.status < 400" in engine)
check("no all-candidates barrier", "for (index, candidate) in candidates.enumerated()" not in engine)
check("no 2x mirror speed contest", "direct.elapsed * 0.5" not in engine)
check("mirrors raced only on direct failure", "for index in 1..<candidates.count" in engine)
check("all candidates viable for probe-gated rotation", "viable: allIndices" in engine)
check("rotation still probe-gates mirrors", "probeOne(candidates[next], index: next)" in engine)

# HEAD leg skipped when Range leg is decisive.
check("head skipped when range decisive", "if length > 0 {\n            headTask.cancel()" in engine)
check("head grace kept for missing length", "withGrace(seconds: 1, headTask)" in engine)

# Ramp / stall-drop / resume machinery untouched.
check("ramp still present", "func rampEval" in engine)
check("stall drop still present", "no data in 5s" in engine)
check("zero-byte watchdog intact", "fireZeroByteWatchdog" in engine)
check("background handoff intact", "sourcebox-bg-handoff" in engine or "handOffToBackground" in engine)
check("resume planner intact", "ResumePlanner.missingRanges" in engine or "missingRanges" in engine)

# UI copy: no speed-test wording left.
check("no 测速中 in engine", "测速中" not in engine)
check("no 测速中 in models", "测速中" not in models)
check("no 测速中 in components", "测速中" not in components)
check("no 测速中 in downloads view", "测速中" not in downloads)
check("连接中 shown while preparing", "连接中…" in models)

# Version pin.
check("version 1.0.34", "MARKETING_VERSION = 1.0.34;" in pbx)
check("build 38", "CURRENT_PROJECT_VERSION = 38;" in pbx)

print(f"fixes_135: {passed} passed, {failed} failed")
raise SystemExit(1 if failed else 0)
