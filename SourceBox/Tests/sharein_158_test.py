#!/usr/bin/env python3
"""1.0.58 share-in 404 fix checks.

Root cause: LocalFileServer only served "/app.ipa", but APK
dispatches request "/app.apk" (extension preserved so the host
routes to the Android core) — the box's own loopback server
404'd and the host surfaced 「错误 HTTP 404」.

Also covers the share-extension classification order fix:
fileURL -> url -> data -> text, and file:// URL items parked
as files instead of queued as links.
"""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
def read(p): return (ROOT / p).read_text(encoding="utf-8")

fails = []
def check(cond, msg):
    print(("PASS " if cond else "FAIL ") + msg)
    if not cond: fails.append(msg)

disp = read("SourceBox/Dispatch.swift")
check('request.contains("/app.ipa")' not in disp,
      "loopback server no longer hardcodes /app.ipa-only guard")
check("requestTargets(request, fileName: self.fileURL.lastPathComponent)" in disp,
      "loopback server matches the served file's real name")
check("static func requestTargets" in disp, "requestTargets helper exists")
check('last == fileName || last == "app.ipa"' in disp,
      "matcher accepts app.apk/app.ipa by file name, legacy app.ipa kept")
check('/\\(fileURL.lastPathComponent)"' in disp,
      "dispatch URL still preserves payload extension for host routing")

# Mirror of the Swift matcher: validate the exact cases that
# broke (app.apk) and must keep working (app.ipa, query, encoded).
def request_targets(request, file_name):
    line = request.split("\r\n", 1)[0] if "\r\n" in request else request.split("\n", 1)[0]
    fields = line.split(" ")
    if len(fields) < 2: return False
    raw = fields[1]
    path = raw.split("?", 1)[0]
    from urllib.parse import unquote
    decoded = unquote(path)
    last = decoded.rstrip("/").split("/")[-1] if decoded.strip("/") else ""
    return last == file_name or last == "app.ipa"

cases = [
    ("GET /app.apk HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n", "app.apk", True),
    ("GET /app.ipa HTTP/1.1\r\n\r\n", "app.ipa", True),
    ("GET /app.ipa HTTP/1.1\r\n\r\n", "app.apk", True),   # legacy LC spelling
    ("GET /app.apk?x=1 HTTP/1.1\r\n\r\n", "app.apk", True),
    ("GET /app%2Eapk HTTP/1.1\r\n\r\n", "app.apk", True),
    ("GET /favicon.ico HTTP/1.1\r\n\r\n", "app.apk", False),
    ("GET / HTTP/1.1\r\n\r\n", "app.ipa", False),
    ("garbage", "app.ipa", False),
    ("GET /app.apk HTTP/1.1\r\n\r\n", "app.ipa", False),  # wrong file must not serve
]
for req, name, want in cases:
    got = request_targets(req, name)
    check(got == want, f"matcher {req.splitlines()[0]!r} vs {name} -> {want} (got {got})")

vc = read("ShareExtension/ShareViewController.swift")
def branch_at(t):
    return vc.index(f"hasItemConformingToTypeIdentifier(UTType.{t}.identifier)")
i_file = branch_at("fileURL")
i_url = branch_at("url")
i_data = branch_at("data")
i_text = branch_at("text")
check(i_file < i_url < i_data < i_text,
      "classification order fileURL -> url -> data -> text")
check("url.isFileURL" in vc and "parkFile(at: url" in vc,
      "file:// URL items are parked as files, not queued as links")
check("func loadFile()" in vc, "file loading shared by fileURL and data branches")

pbx = read("SourceBox.xcodeproj/project.pbxproj")
check(pbx.count("MARKETING_VERSION = 1.0.58;") == 4, "version 1.0.58 in all 4 configs")
check(pbx.count("CURRENT_PROJECT_VERSION = 62;") == 4, "build 62 in all 4 configs")
check("1.0.57" not in pbx, "no stale 1.0.57 left in pbxproj")

print()
if fails:
    print(f"{len(fails)} FAILURES")
    sys.exit(1)
print("ALL PASS")
