#!/bin/bash
set -euo pipefail

SDK="${AE_SDK_DIR:-$HOME/Developer/AfterEffectsSDK/Examples}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJ_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SRC_DIR="$PROJ_DIR/src"
BUILD_DIR="$PROJ_DIR/build_win"
OUT_AEX="$BUILD_DIR/PrecompUnfold.aex"

if ! command -v x86_64-w64-mingw32-g++ >/dev/null 2>&1; then
    echo "ERROR: x86_64-w64-mingw32-g++ not found. Install mingw-w64 (e.g. 'brew install mingw-w64')." >&2
    exit 1
fi
if [ ! -d "$SDK/Headers" ]; then
    echo "ERROR: Adobe After Effects SDK not found at $SDK (set AE_SDK_DIR)." >&2
    exit 1
fi

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

echo "[1/4] Generating Windows PiPL resource, embedded JSX, and ABI compat header..."
python3 "$SCRIPT_DIR/gen_win_assets.py" \
    --jsx "$SCRIPT_DIR/precomp_unfold_core.jsx" \
    --out-dir "$BUILD_DIR" \
    --mingw-compat

echo "[2/4] Compiling Windows resource (.rc -> .res.o)..."
x86_64-w64-mingw32-windres \
    -I "$BUILD_DIR" \
    -I "$SRC_DIR" \
    "$SRC_DIR/PrecompUnfold_Win.rc" \
    -O coff \
    -o "$BUILD_DIR/PrecompUnfold_Win.res.o"

echo "[3/4] Cross-compiling PrecompUnfold.aex (Windows x64)..."
x86_64-w64-mingw32-g++ \
    -std=c++17 -O2 -Wall -Wextra -Wno-unused-parameter -Wno-unknown-pragmas -Wno-multichar \
    -shared -mwindows -static \
    -DMSWindows -DWIN32 -D_WIN32 -D_WINDOWS -DWIN_ENV=1 -DNDEBUG \
    -ffile-prefix-map="$PROJ_DIR=." \
    -ffile-prefix-map="$SDK=AE_SDK" \
    -ffile-prefix-map="$HOME=~" \
    -I "$BUILD_DIR" \
    -I "$SDK/Headers" \
    -I "$SDK/Headers/SP" \
    -I "$SDK/Headers/Win" \
    -I "$SDK/Util" \
    -I "$SDK/Resources" \
    -include "$BUILD_DIR/compat/A.h" \
    "$SRC_DIR/PrecompUnfold_Win.cpp" \
    "$SDK/Util/AEGP_SuiteHandler.cpp" \
    "$SDK/Util/MissingSuiteError.cpp" \
    "$BUILD_DIR/PrecompUnfold_Win.res.o" \
    "$SRC_DIR/PrecompUnfold_Win.def" \
    -luser32 -lkernel32 \
    -s \
    -o "$OUT_AEX"

echo "[4/4] Verifying Windows x64 PE DLL..."
file "$OUT_AEX"
echo "Exported symbols:"
x86_64-w64-mingw32-objdump -p "$OUT_AEX" | awk '/\[Ordinal\/Name Pointer\] Table/,/^$/'
echo "DLL imports:"
IMPORTS="$(x86_64-w64-mingw32-objdump -p "$OUT_AEX" | grep "DLL Name:")"
echo "$IMPORTS"
if echo "$IMPORTS" | grep -i -E "libwinpthread|libstdc\+\+|libgcc|mingw"; then
    echo "ERROR: Unexpected MinGW runtime DLL dependency detected!" >&2
    exit 1
fi

echo "WIN64_BUILD_OK: $OUT_AEX"
