#!/usr/bin/env bash
# 秀人岛本地构建（Linux + Swift 6.4.3 + Darwin SDK 27.2），照 MimicStore local-build.sh。
# Jonny 2026-12-23 18:31 批准 Dock 同步并本地构建发布 1.0.36 (37)。
set -euo pipefail

SRC="$HOME/workspace/XiurenDao"
APP_SRC="$SRC/XiurenDao"
WORK="$HOME/workspace/XiurenDao/local-build"
VERSION="1.0.39"
BUILD="40"
BID="com.jonny.xiurendao"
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
SWEETPAD="$HOME/workspace/toolchains/sweetpad/sweetpad"

echo "SDK: $SDK"
rm -rf "$WORK"
mkdir -p "$WORK/Payload/XiurenDao.app" "$WORK/cache"
APP="$WORK/Payload/XiurenDao.app"

echo "== swiftc =="
swiftc -target "arm64-apple-ios$MIN_IOS" -sdk "$SDK" -resource-dir "$SWIFT_RES" \
    -module-cache-path "$WORK/cache/swift-modules" -swift-version 5 -O -wmo \
    -parse-as-library \
    -Xfrontend -enable-cross-import-overlays \
    -load-plugin-executable "$MACROS#SwiftUIMacros" \
    -load-plugin-library "$PLUGINS/libObservationMacros.so" \
    -load-plugin-executable "$MACROS#AppIntentsMacros" \
    -module-name XiurenDao \
    "-ld-path=$LD" -Xclang-linker -mlinker-version=1200 \
    -Xlinker -platform_version -Xlinker ios -Xlinker "$MIN_IOS" -Xlinker "$RECORDED_SDK" \
    -Xlinker "$CLANG_RT" \
    -Xlinker -rpath -Xlinker @executable_path/Frameworks \
    -o "$APP/XiurenDao" \
    "$APP_SRC"/*.swift
chmod +x "$APP/XiurenDao"
file "$APP/XiurenDao"

echo "== actool =="
mkdir -p "$WORK/car-out"
ln -sf "$SWEETPAD" "$WORK/actool"
"$WORK/actool" --compile "$WORK/car-out" --platform iphoneos \
    --minimum-deployment-target "$MIN_IOS" --app-icon AppIcon \
    --output-partial-info-plist "$WORK/car-out/partial.plist" \
    --target-device iphone --target-device ipad \
    --errors --warnings --notices "$APP_SRC/Assets.xcassets"
cp "$WORK/car-out/Assets.car" "$APP/Assets.car"
ls -la "$APP/Assets.car"

echo "== loose icons =="
ICONSET="$APP_SRC/Assets.xcassets/AppIcon.appiconset"
cp "$ICONSET/AppIcon180.png" "$APP/AppIcon60x60@3x.png"
cp "$ICONSET/AppIcon120.png" "$APP/AppIcon60x60@2x.png"
cp "$ICONSET/AppIcon167.png" "$APP/AppIcon83.5x83.5@2x~ipad.png"
cp "$ICONSET/AppIcon152.png" "$APP/AppIcon76x76@2x~ipad.png"
printf 'APPL????' > "$APP/PkgInfo"

echo "== Info.plist =="
python3 - "$APP/Info.plist" "$VERSION" "$BUILD" "$BID" "$MIN_IOS" <<'PY'
import plistlib, sys
dst, version, build, bid, min_ios = sys.argv[1:6]
icon_files = ['AppIcon60x60', 'AppIcon76x76', 'AppIcon83.5x83.5']
info = {
    'BuildMachineOSBuild': '25A100',
    'CFBundleDevelopmentRegion': 'en',
    'CFBundleDisplayName': '秀人岛',
    'CFBundleExecutable': 'XiurenDao',
    'CFBundleIcons': {'CFBundlePrimaryIcon': {
        'CFBundleIconFiles': icon_files, 'CFBundleIconName': 'AppIcon'}},
    'CFBundleIcons~ipad': {'CFBundlePrimaryIcon': {
        'CFBundleIconFiles': icon_files, 'CFBundleIconName': 'AppIcon'}},
    'CFBundleIdentifier': bid,
    'CFBundleInfoDictionaryVersion': '6.0',
    'CFBundleName': 'XiurenDao',
    'CFBundlePackageType': 'APPL',
    'CFBundleShortVersionString': version,
    'CFBundleSupportedPlatforms': ['iPhoneOS'],
    'CFBundleVersion': build,
    'DTCompiler': 'com.apple.compilers.llvm.clang.1_0',
    'DTPlatformName': 'iphoneos',
    'DTPlatformVersion': '27.2',
    'DTSDKName': 'iphoneos27.2',
    'DTXcode': '2700',
    'DTXcodeBuild': '27A100',
    'LSRequiresIPhoneOS': True,
    'MinimumOSVersion': min_ios,
    'NSAccentColorName': 'AccentColor',
    'NSFaceIDUsageDescription': '用于应用锁解锁',
    'NSPhotoLibraryAddUsageDescription': '保存图片到「秀人岛」相簿',
    'NSPhotoLibraryUsageDescription': '保存图片到「秀人岛」相簿',
    'UIApplicationSceneManifest': {
        'UIApplicationSupportsMultipleScenes': True, 'UISceneConfigurations': {}},
    'UIDeviceFamily': [1, 2],
    'UILaunchStoryboardName': '',
    'UIRequiredDeviceCapabilities': ['arm64'],
    'UISupportedInterfaceOrientations~iphone': ['UIInterfaceOrientationPortrait'],
}
with open(dst, 'wb') as f:
    plistlib.dump(info, f, fmt=plistlib.FMT_XML)
print('Info.plist:', version, build, bid, min_ios)
PY

echo "== sign =="
python3 - "$APP" "$BID" <<'PY'
import os, sys
sys.path.insert(0, os.path.expanduser('~/workspace/zc-source/Scripts/zc'))
import codesign as cs
app, bid = sys.argv[1:3]
TEAM = 'AAAAA11111'
ent = {
    'application-identifier': f'{TEAM}.{bid}',
    'com.apple.developer.team-identifier': TEAM,
}
executable = os.path.join(app, 'XiurenDao')
resources = cs.code_resources(app, executable)
os.makedirs(os.path.join(app, '_CodeSignature'), exist_ok=True)
with open(os.path.join(app, '_CodeSignature', 'CodeResources'), 'wb') as f:
    f.write(resources)
with open(os.path.join(app, 'Info.plist'), 'rb') as f:
    info_plist = f.read()
ident = cs.sign_macho(executable, bid, ent, info_plist, resources)
print('signed:', ident)
PY

echo "== package =="
(cd "$WORK" && zip -qrX -y "XiurenDao-$VERSION.ipa" Payload)
ls -lh "$WORK/XiurenDao-$VERSION.ipa"
shasum -a 256 "$WORK/XiurenDao-$VERSION.ipa"
echo "DONE"
