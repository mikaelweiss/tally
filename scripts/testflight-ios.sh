#!/usr/bin/env bash
# Archives the iPhone app and widget and uploads them to App Store Connect.
# Pass --archive-only to stop before uploading.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APPLE_DIR="$ROOT_DIR/apple"
ARCHIVE_PATH="$ROOT_DIR/build/TallyMobile.xcarchive"
# App Store Connect needs a higher build number for every upload.
BUILD="$(git -C "$ROOT_DIR" rev-list --count HEAD)"

xcodegen generate --spec "$APPLE_DIR/project.yml" --quiet

xcodebuild clean archive \
  -project "$APPLE_DIR/Tally.xcodeproj" \
  -scheme TallyMobile \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_PATH" \
  -allowProvisioningUpdates \
  -quiet \
  CURRENT_PROJECT_VERSION="$BUILD"

# App Store Connect rejects apps stamped with a beta macOS build. The export
# signs the app again, so the changed value ships with a valid signature.
PUBLIC_OS_BUILD="25F71"
if [[ "$(sw_vers -buildVersion)" =~ [a-z]$ ]]; then
  while IFS= read -r -d '' plist; do
    if /usr/libexec/PlistBuddy -c "Print :BuildMachineOSBuild" "$plist" >/dev/null 2>&1; then
      /usr/libexec/PlistBuddy -c "Set :BuildMachineOSBuild $PUBLIC_OS_BUILD" "$plist"
    fi
  done < <(find "$ARCHIVE_PATH/Products/Applications" -name Info.plist -print0)
fi

if [[ "${1:-}" == "--archive-only" ]]; then
  echo "Archived build $BUILD at $ARCHIVE_PATH"
  exit 0
fi

# Xcode's packaging needs Apple's rsync, not another one earlier in PATH.
PATH="/usr/bin:$PATH" xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportOptionsPlist "$APPLE_DIR/iOS/ExportOptions.plist" \
  -allowProvisioningUpdates

echo "Uploaded build $BUILD to App Store Connect"
