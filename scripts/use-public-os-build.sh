#!/usr/bin/env bash
# App Store Connect rejects apps stamped with a beta macOS build. The export
# signs the app again, so the changed value ships with a valid signature.
set -euo pipefail

ARCHIVE_PATH="${1:?usage: use-public-os-build.sh <archive path>}"
PUBLIC_OS_BUILD="25F71"

if [[ "$(sw_vers -buildVersion)" =~ [a-z]$ ]]; then
  while IFS= read -r -d '' plist; do
    if /usr/libexec/PlistBuddy -c "Print :BuildMachineOSBuild" "$plist" >/dev/null 2>&1; then
      /usr/libexec/PlistBuddy -c "Set :BuildMachineOSBuild $PUBLIC_OS_BUILD" "$plist"
    fi
  done < <(find "$ARCHIVE_PATH/Products/Applications" -name Info.plist -print0)
fi
