#!/usr/bin/env bash
# SourceBox LiveContainer AddOn dylib build (Linux + Swift + Darwin SDK).
# One codebase, two forms: compiles the SAME shared sources as the
# guest app (sourcebox-1074-work) with -D SOURCEBOX_ADDON, swapping
# only the entry point (AddOnEntry.swift + AddOnConstructor.m
# instead of SourceBoxApp.swift @main).
set -euo pipefail
ADDON="$HOME/workspace/sourcebox-addon"
APP_SRC="$HOME/workspace/sourcebox-1074-work/SourceBox/SourceBox"
WORK="$ADDON/build"
MIN_IOS="16.0"
RECORDED_SDK="27.2"

export PATH="$HOME/workspace/toolchains/swift-6.4.3-RELEASE-ubuntu24.04/usr/bin:/usr/lib/llvm-23/bin:$PATH"
export LC_ALL=en_US.UTF-8
SDK_BUNDLE="$HOME/.swiftpm/swift-sdks/darwin.artifactbundle"
SDK="$(find "$SDK_BUNDLE/Developer/Platforms/iPhoneOS.platform/Developer/SDKs" -maxdepth 1 -name 'iPhoneOS[0-9]*.sdk' | sort -V | tail -n 1)"
TOOLCHAIN_LIB="$SDK_BUNDLE/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib"
LD="$SDK_BUNDLE/toolset/bin/orig/ld64.lld"
CLANG_RT="$(ls "$TOOLCHAIN_LIB"/clang/*/lib/darwin/libclang_rt.ios.a | sort -V | tail -n 1)"
SWIFT_RES="$TOOLCHAIN_LIB/swift"
MACROS="$SDK_BUNDLE/OpenAppleMacrosServer"
PLUGINS="$(dirname "$(readlink -f "$(command -v swiftc)")")/../lib/swift/host/plugins"

echo "SDK: $SDK"
rm -rf "$WORK"
mkdir -p "$WORK/cache"

echo "== clang constructor =="
clang -target "arm64-apple-ios$MIN_IOS" -isysroot "$SDK" -fobjc-arc -O2 \
  -c "$ADDON/src/AddOnConstructor.m" -o "$WORK/AddOnConstructor.o"

# Shared sources: everything except the guest @main entry.
SOURCES=()
for f in "$APP_SRC"/*.swift; do
  [ "$(basename "$f")" = "SourceBoxApp.swift" ] && continue
  SOURCES+=("$f")
done
SOURCES+=("$ADDON/src/AddOnEntry.swift")
echo "sources: ${#SOURCES[@]} swift files"

echo "== swiftc dylib =="
swiftc -target "arm64-apple-ios$MIN_IOS" -sdk "$SDK" -resource-dir "$SWIFT_RES" \
  -module-cache-path "$WORK/cache/swift-modules" -swift-version 5 -O -wmo \
  -parse-as-library -emit-library \
  -D SOURCEBOX_ADDON \
  -Xfrontend -enable-cross-import-overlays \
  -load-plugin-executable "$MACROS#SwiftUIMacros" \
  -load-plugin-library "$PLUGINS/libObservationMacros.so" \
  -load-plugin-executable "$MACROS#AppIntentsMacros" \
  -module-name SourceBoxAddOn \
  "-ld-path=$LD" -Xclang-linker -mlinker-version=1200 \
  -Xlinker -platform_version -Xlinker ios -Xlinker "$MIN_IOS" -Xlinker "$RECORDED_SDK" \
  -Xlinker "$CLANG_RT" \
  -Xlinker -install_name -Xlinker @rpath/SourceBox.dylib \
  -o "$ADDON/SourceBox.dylib" \
  "${SOURCES[@]}" "$WORK/AddOnConstructor.o"

/usr/lib/llvm-23/bin/llvm-strip -x "$ADDON/SourceBox.dylib"
file "$ADDON/SourceBox.dylib"
ls -lh "$ADDON/SourceBox.dylib"
shasum -a 256 "$ADDON/SourceBox.dylib"
echo DONE
