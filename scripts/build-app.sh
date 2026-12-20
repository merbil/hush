#!/bin/zsh
# Builds Hush.app and the hushctl test tool from the Swift package (Apple Silicon only).
#   scripts/build-app.sh            → build/Hush.app and build/hushctl
#   scripts/build-app.sh --install  → also copies Hush.app to /Applications and opens it
set -euo pipefail

cd "$(dirname "$0")/.."
APP="build/Hush.app"
FLAGS=(-c release --triple arm64-apple-macosx14.0 --scratch-path .build/release-arm64)

swift build "${FLAGS[@]}"
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Hush" "$APP/Contents/MacOS/Hush"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # from scripts/make-icon.sh
cp RELEASE_NOTES.md LICENSE "$APP/Contents/Resources/"
cp "$BIN/hushctl" build/hushctl

# A stable local identity keeps launch-at-login attached across rebuilds; ad-hoc otherwise.
IDENTITY="-"
for candidate in "Hush Local Signing" "Glow Local Signing"; do
  if security find-identity -p codesigning 2>/dev/null | grep -q "\"$candidate\""; then
    IDENTITY="$candidate"; break
  fi
done
codesign --force --options runtime --sign "$IDENTITY" --identifier com.merterbil.hush "$APP"
codesign --force --sign "$IDENTITY" build/hushctl
echo "Signed with ${IDENTITY/#-/ad-hoc}"
echo "Built $APP and build/hushctl"

# Keep macOS from registering this copy next to the one in /Applications (see Perch, 2026-11-03).
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/$APP" 2>/dev/null || true

if [[ "${1:-}" == "--install" ]]; then
  osascript -e 'tell application id "com.merterbil.hush" to quit' 2>/dev/null || true
  sleep 1
  rm -rf /Applications/Hush.app
  cp -R "$APP" /Applications/
  open /Applications/Hush.app
  echo "Installed to /Applications and launched."
fi
