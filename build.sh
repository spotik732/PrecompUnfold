#!/bin/bash
set -e

SDK="${AE_SDK_DIR:-$HOME/Developer/AfterEffectsSDK/Examples}"
PROJ_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_DIR="$PROJ_DIR/src"
SCRIPTS_DIR="$PROJ_DIR/scripts"
BUILD_BUNDLE="$PROJ_DIR/build/PrecompUnfold.plugin"
OUT_BUNDLE="/Library/Application Support/Adobe/Common/Plug-ins/7.0/MediaCore/PrecompUnfold.plugin"

rm -rf "$PROJ_DIR/build"
mkdir -p "$BUILD_BUNDLE/Contents/MacOS"
mkdir -p "$BUILD_BUNDLE/Contents/Resources"

echo "[1/5] Compiling PrecompUnfold.mm (arm64)..."
clang++ -std=c++17 -O2 -arch arm64 -bundle \
  -D__MACH__ \
  -ffile-prefix-map="$PROJ_DIR=." \
  -ffile-prefix-map="$SDK=AE_SDK" \
  -ffile-prefix-map="$HOME=~" \
  -I"$SDK/Headers" \
  -I"$SDK/Headers/SP" \
  -I"$SDK/Headers/Win" \
  -I"$SDK/Util" \
  -I"$SDK/Resources" \
  -framework Cocoa \
  -framework QuartzCore \
  "$SRC_DIR/PrecompUnfold.mm" \
  "$SDK/Util/AEGP_SuiteHandler.cpp" \
  "$SDK/Util/MissingSuiteError.cpp" \
  -o "$BUILD_BUNDLE/Contents/MacOS/PrecompUnfold"

echo "[2/5] Compiling PiPL resource..."
/usr/bin/Rez -o "$BUILD_BUNDLE/Contents/Resources/PrecompUnfold.rsrc" \
  -useDF \
  -d AE_OS_MAC=1 \
  -i "$SDK/Headers" \
  -i "$SDK/Resources" \
  "$SRC_DIR/PrecompUnfold_PiPL.r"

echo "[3/5] Copying Info.plist, PkgInfo, and core script..."
cp "$SRC_DIR/Info.plist" "$BUILD_BUNDLE/Contents/Info.plist"
cp "$SCRIPTS_DIR/precomp_unfold_core.jsx" "$BUILD_BUNDLE/Contents/Resources/precomp_unfold_core.jsx"
printf 'AEgxFXTC' > "$BUILD_BUNDLE/Contents/PkgInfo"

echo "[4/5] Signing bundle..."
codesign --force --deep --sign - "$BUILD_BUNDLE"

echo "[5/5] Installing to MediaCore..."
rm -rf "$OUT_BUNDLE"
cp -R "$BUILD_BUNDLE" "$OUT_BUNDLE"

echo "BUILD_AND_INSTALL_OK: $OUT_BUNDLE"
