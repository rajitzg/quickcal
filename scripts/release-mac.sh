#!/usr/bin/env bash
# Builds the Mac app for release and installs it in /Applications.
#
#   scripts/release-mac.sh
#
# Signing: choose "Sign to Run Locally" once in Xcode (Runner → Signing &
# Capabilities). The app needs no Apple developer account, and the build
# doesn't expire.
set -euo pipefail
cd "$(dirname "$0")/.."

app_name=taskflow
built="build/macos/Build/Products/Release/$app_name.app"
installed="/Applications/$app_name.app"

echo "▸ Building the release"
flutter build macos --release

echo "▸ Installing in /Applications"
# Quit the running copy first, if any.
osascript -e "tell application \"$app_name\" to quit" 2>/dev/null || true
sleep 1
rm -rf "$installed"
cp -R "$built" "$installed"

echo "✓ Installed $installed"
open "$installed"
