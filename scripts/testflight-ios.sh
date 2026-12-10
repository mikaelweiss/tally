#!/usr/bin/env bash
# Archives and uploads Tally iOS + WidgetKit extension to TestFlight.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
IOS_DIR="$ROOT_DIR/apple/iOS"
ARCHIVE_PATH="/tmp/TallyMobile.xcarchive"
EXPORT_PATH="/tmp/TallyMobileExport"

cd "$IOS_DIR"
xcodegen generate --spec project.yml --quiet

xcodebuild clean archive \
  -project TallyMobile.xcodeproj \
  -scheme TallyMobile \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE_PATH"

echo "Archive ready at $ARCHIVE_PATH. Configure ExportOptions-ios.plist with your App Store Connect key to upload to TestFlight."
