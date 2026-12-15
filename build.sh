#!/bin/bash
# Builds a universal (Apple silicon + Intel) Chill Dock.app into ./build
# and zips it as ./build/ChillDock.zip.
#
#   ./build.sh            build only
#   ./build.sh --install  build, copy to ~/Applications and launch
#
# Needs Apple's Command Line Tools (run `xcode-select --install` once if swiftc is missing).
set -euo pipefail
cd "$(dirname "$0")"

NAME="Chill Dock"
EXE="ChillDock"
BUNDLE_ID="com.lukethorssen.chilldock"
APP="build/$NAME.app"

rm -rf build
mkdir -p "$APP/Contents/MacOS"

for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13" -o "build/$EXE-$arch" Sources/main.swift
done
lipo -create -output "$APP/Contents/MacOS/$EXE" "build/$EXE-arm64" "build/$EXE-x86_64"
rm "build/$EXE-arm64" "build/$EXE-x86_64"

cp Info.plist "$APP/Contents/Info.plist"
# The release workflow passes VERSION from the git tag (v1.2.3 -> 1.2.3).
if [[ -n "${VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
fi
codesign --force -s - "$APP"
ditto -c -k --norsrc --noextattr --keepParent "$APP" build/ChillDock.zip

echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/$EXE"))"

if [[ "${1:-}" == "--install" ]]; then
  DEST="$HOME/Applications/$NAME.app"
  pkill -x "$EXE" 2>/dev/null || true
  # Every build gets a new signature, which quietly voids the old Accessibility
  # approval. Clear it so macOS asks fresh instead of showing a dead toggle.
  tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
  mkdir -p "$HOME/Applications"
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  open "$DEST"
  echo "Installed at $DEST"
fi
