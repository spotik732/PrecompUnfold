#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
DEST_DIR="/Library/Application Support/Adobe/Common/Plug-ins/7.0/MediaCore"
DEST_BUNDLE="$DEST_DIR/PrecompUnfold.plugin"

if [ "${1:-}" = "--uninstall" ]; then
    echo "Removing $DEST_BUNDLE..."
    if [ -w "$DEST_DIR" ] || [ ! -e "$DEST_BUNDLE" ]; then
        rm -rf "$DEST_BUNDLE"
    else
        sudo rm -rf "$DEST_BUNDLE"
    fi
    echo "PrecompUnfold uninstalled. Restart After Effects."
    exit 0
fi

# Locate PrecompUnfold.plugin (either next to this script in a release zip, or in build/)
SRC_BUNDLE=""
if [ -d "$SCRIPT_DIR/PrecompUnfold.plugin" ]; then
    SRC_BUNDLE="$SCRIPT_DIR/PrecompUnfold.plugin"
elif [ -d "$REPO_ROOT/PrecompUnfold.plugin" ]; then
    SRC_BUNDLE="$REPO_ROOT/PrecompUnfold.plugin"
elif [ -d "$REPO_ROOT/build/PrecompUnfold.plugin" ]; then
    SRC_BUNDLE="$REPO_ROOT/build/PrecompUnfold.plugin"
else
    echo "Prebuilt PrecompUnfold.plugin not found — building from source..."
    bash "$REPO_ROOT/build.sh"
    exit 0
fi

echo "Installing PrecompUnfold.plugin -> $DEST_BUNDLE"
if [ -w "$DEST_DIR" ]; then
    mkdir -p "$DEST_DIR"
    rm -rf "$DEST_BUNDLE"
    cp -R "$SRC_BUNDLE" "$DEST_BUNDLE"
    xattr -cr "$DEST_BUNDLE" 2>/dev/null || true
else
    sudo mkdir -p "$DEST_DIR"
    sudo rm -rf "$DEST_BUNDLE"
    sudo cp -R "$SRC_BUNDLE" "$DEST_BUNDLE"
    sudo xattr -cr "$DEST_BUNDLE" 2>/dev/null || true
fi

echo "Installed successfully! Restart Adobe After Effects to activate PrecompUnfold."
