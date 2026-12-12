#!/usr/bin/env bash
# Archives the Mac App Store build of the latest macOS release and uploads it to App Store Connect.
# Pass --archive-only to stop before uploading.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APPLE_DIR="$ROOT_DIR/apple"
ARCHIVE_PATH="$ROOT_DIR/build/TallyAppStore.xcarchive"
SERVERS_DIR="$ROOT_DIR/build/servers"
PACKED_DIR="$APPLE_DIR/macOS/AppStore/Binaries"
TAG="$(git -C "$ROOT_DIR" describe --tags --match 'macos-v*' --abbrev=0)"
VERSION="${TAG#macos-v}"
# App Store Connect needs a higher build number for every upload.
BUILD="$(git -C "$ROOT_DIR" rev-list --count HEAD)"

OUT_DIR="$SERVERS_DIR" TALLY_VERSION="$VERSION" "$ROOT_DIR/scripts/build-server.sh"
# App Store uploads reject any program in the app that isn't sandboxed, so the servers ship compressed.
find "$PACKED_DIR" -name '*.gz' -delete
for server in "$SERVERS_DIR"/tally-server-*; do
  gzip -9 -c "$server" > "$PACKED_DIR/$(basename "$server").gz"
done

xcodegen generate --spec "$APPLE_DIR/project.yml" --quiet

xcodebuild clean archive \
  -project "$APPLE_DIR/Tally.xcodeproj" \
  -scheme TallyAppStore \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  -quiet \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD"

"$ROOT_DIR/scripts/use-public-os-build.sh" "$ARCHIVE_PATH"

if [[ "${1:-}" == "--archive-only" ]]; then
  echo "Archived Tally $VERSION ($BUILD) at $ARCHIVE_PATH"
  exit 0
fi

# Xcode's packaging needs Apple's rsync, not another one earlier in PATH.
PATH="/usr/bin:$PATH" xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportOptionsPlist "$APPLE_DIR/AppStoreExportOptions.plist" \
  -allowProvisioningUpdates

echo "Uploaded Tally $VERSION ($BUILD) to App Store Connect"
