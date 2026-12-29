#!/usr/bin/env bash
# SourceBox 1.0.74 本地构建（Linux + Swift + Darwin SDK），照 MeiRenTu local-build.sh。
set -euo pipefail
SRC="$HOME/workspace/sourcebox-1074-work"
APP_SRC="$SRC/SourceBox/SourceBox"
EXT_SRC="$SRC/SourceBox/ShareExtension"
WORK="$SRC/local-build"
VERSION="1.0.115"
BUILD="122"
BID="com.jonny.sourcebox"
EXT_BID="com.jonny.sourcebox.ShareExtension"
MIN_IOS="16.0"
RECORDED_SDK="27.2"
BUILD_DATE="$(TZ=Asia/Shanghai date +%F)"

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

echo "SDK: $SDK buildDate=$BUILD_DATE"
rm -rf "$WORK"
mkdir -p "$WORK/Payload/SourceBox.app/PlugIns/ShareExtension.appex" "$WORK/cache"
APP="$WORK/Payload/SourceBox.app"
EXT="$APP/PlugIns/ShareExtension.appex"

compile() { # module output extra-flags... -- sources...
  local module="$1" out="$2"; shift 2
  local extra=()
  while [ "$1" != "--" ]; do extra+=("$1"); shift; done
  shift
  swiftc "${extra[@]}" -target "arm64-apple-ios$MIN_IOS" -sdk "$SDK" -resource-dir "$SWIFT_RES" \
    -module-cache-path "$WORK/cache/swift-modules-$module" -swift-version 5 -O -wmo \
    -parse-as-library \
    -Xfrontend -enable-cross-import-overlays \
    -load-plugin-executable "$MACROS#SwiftUIMacros" \
    -load-plugin-library "$PLUGINS/libObservationMacros.so" \
    -load-plugin-executable "$MACROS#AppIntentsMacros" \
    -module-name "$module" \
    "-ld-path=$LD" -Xclang-linker -mlinker-version=1200 \
    -Xlinker -platform_version -Xlinker ios -Xlinker "$MIN_IOS" -Xlinker "$RECORDED_SDK" \
    -Xlinker "$CLANG_RT" \
    -Xlinker -rpath -Xlinker @executable_path/Frameworks \
    -o "$out" "$@"
  chmod +x "$out"
  /usr/lib/llvm-23/bin/llvm-strip -x "$out"
  file "$out"
}

echo "== swiftc app =="
compile SourceBox "$APP/SourceBox" -- "$APP_SRC"/*.swift
echo "== swiftc extension =="
compile ShareExtension "$EXT/ShareExtension" -application-extension -Xlinker -e -Xlinker _NSExtensionMain -- "$EXT_SRC"/*.swift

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

echo "== loose icons (4, icon minimization) =="
ICONSET="$APP_SRC/Assets.xcassets/AppIcon.appiconset"
cp "$ICONSET/AppIcon180.png" "$APP/AppIcon60x60@3x.png"
cp "$ICONSET/AppIcon120.png" "$APP/AppIcon60x60@2x.png"
cp "$ICONSET/AppIcon167.png" "$APP/AppIcon83.5x83.5@2x~ipad.png"
cp "$ICONSET/AppIcon152.png" "$APP/AppIcon76x76@2x~ipad.png"
printf 'APPL????' > "$APP/PkgInfo"
printf 'XPC!????' > "$EXT/PkgInfo"

echo "== Info.plist =="
python3 - "$SRC" "$APP" "$EXT" "$VERSION" "$BUILD" "$BID" "$EXT_BID" "$MIN_IOS" "$BUILD_DATE" <<'PY'
import plistlib, sys, os
src, app, ext, version, build, bid, ext_bid, min_ios, build_date = sys.argv[1:10]
def load(p):
    with open(p,'rb') as f: return plistlib.load(f)
def dump(info,p):
    with open(p,'wb') as f: plistlib.dump(info,f,fmt=plistlib.FMT_XML)
icon_files=['AppIcon60x60','AppIcon76x76','AppIcon83.5x83.5']
info=load(os.path.join(src,'SourceBox/SourceBox/Info.plist'))
info.update({
 'BuildMachineOSBuild':'25A100','CFBundleExecutable':'SourceBox','CFBundleIdentifier':bid,
 'CFBundleName':'SourceBox','CFBundleShortVersionString':version,'CFBundleVersion':build,
 'CFBundleSupportedPlatforms':['iPhoneOS'],'DTCompiler':'com.apple.compilers.llvm.clang.1_0',
 'DTPlatformName':'iphoneos','DTPlatformVersion':'27.2','DTSDKName':'iphoneos27.2',
 'DTXcode':'2700','DTXcodeBuild':'27A100','MinimumOSVersion':min_ios,
 'SourceBoxBuildDate':build_date,'UIDeviceFamily':[1,2],
 'UIRequiredDeviceCapabilities':['arm64'],
 'CFBundleIcons':{'CFBundlePrimaryIcon':{'CFBundleIconFiles':icon_files,'CFBundleIconName':'AppIcon'}},
 'CFBundleIcons~ipad':{'CFBundlePrimaryIcon':{'CFBundleIconFiles':icon_files,'CFBundleIconName':'AppIcon'}},
})
dump(info, os.path.join(app,'Info.plist'))
einfo=load(os.path.join(src,'SourceBox/ShareExtension/Info.plist'))
einfo.update({
 'BuildMachineOSBuild':'25A100','CFBundleExecutable':'ShareExtension','CFBundleIdentifier':ext_bid,
 'CFBundleName':'ShareExtension','CFBundleShortVersionString':version,'CFBundleVersion':build,
 'CFBundleSupportedPlatforms':['iPhoneOS'],'DTPlatformName':'iphoneos','DTPlatformVersion':'27.2',
 'DTSDKName':'iphoneos27.2','DTXcode':'2700','DTXcodeBuild':'27A100','MinimumOSVersion':min_ios,
 'UIDeviceFamily':[1,2],
})
einfo['NSExtension']['NSExtensionPrincipalClass']='ShareExtension.ShareViewController'
dump(einfo, os.path.join(ext,'Info.plist'))
print('Info.plist app/ext:', version, build, bid, ext_bid, min_ios, build_date)
PY

echo "== sign extension then app =="
python3 - "$APP" "$EXT" "$BID" "$EXT_BID" <<'PY'
import os, sys
sys.path.insert(0, os.path.expanduser('~/workspace/zc-source/Scripts/zc'))
import codesign as cs
app, ext, bid, ext_bid = sys.argv[1:5]
TEAM='AAAAA11111'
def sign(bundle, exe_name, identifier):
    ent={'application-identifier':f'{TEAM}.{identifier}',
         'com.apple.developer.team-identifier':TEAM,
         'com.apple.security.application-groups':['group.app.reiko.zeus']}
    executable=os.path.join(bundle, exe_name)
    resources=cs.code_resources(bundle, executable)
    os.makedirs(os.path.join(bundle,'_CodeSignature'), exist_ok=True)
    with open(os.path.join(bundle,'_CodeSignature','CodeResources'),'wb') as f: f.write(resources)
    with open(os.path.join(bundle,'Info.plist'),'rb') as f: info=f.read()
    print('signed:', cs.sign_macho(executable, identifier, ent, info, resources))
sign(ext,'ShareExtension',ext_bid)
sign(app,'SourceBox',bid)
PY

echo "== package =="
(cd "$WORK" && zip -qrX -y "SourceBox-$VERSION.ipa" Payload && cp "SourceBox-$VERSION.ipa" SourceBox.ipa)
ls -lh "$WORK/SourceBox-$VERSION.ipa"
shasum -a 256 "$WORK/SourceBox-$VERSION.ipa"
echo DONE
