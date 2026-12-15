#!/usr/bin/env bash
# Builds the Mac app for release and installs it in /Applications.
#
# With a free Apple ID, the signing profile Xcode makes lasts 7 days, after
# which macOS says "taskflow can't be opened". Run this again then: it lets
# Xcode renew the profile, rebuilds, and replaces the installed app.
#
#   scripts/release-mac.sh
#
# Needs the Team set once in Xcode (Runner → Signing & Capabilities).
set -euo pipefail
cd "$(dirname "$0")/.."

app_name=taskflow
built="build/macos/Build/Products/Release/$app_name.app"
installed="/Applications/$app_name.app"

echo "▸ Updating Flutter's generated Xcode settings"
flutter pub get >/dev/null

echo "▸ Renewing the signing profile (Xcode)"
# -allowProvisioningUpdates lets Xcode fetch a fresh profile, which
# `flutter build` can't ask for. The build output here is thrown away.
xcodebuild \
  -workspace macos/Runner.xcworkspace \
  -scheme Runner \
  -configuration Release \
  -derivedDataPath build/macos-signing \
  -allowProvisioningUpdates \
  -quiet \
  build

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
