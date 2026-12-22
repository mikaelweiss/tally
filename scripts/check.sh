#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

base="$(git merge-base HEAD origin/main)"
changed="$({ git diff --name-only "$base"; git ls-files --others --exclude-standard; } | sort -u)"
touches() { grep -Eq "$1" <<< "$changed"; }

if touches '^server/'; then
  echo "== server"
  unformatted="$(gofmt -l server)"
  if [ -n "$unformatted" ]; then
    echo "Run gofmt -w on:"
    echo "$unformatted"
    exit 1
  fi
  (cd server && go vet ./... && go test ./...)
fi

if touches '^apple/.*\.swift$|^\.swiftformat$'; then
  echo "== Swift formatting"
  swiftformat --lint --quiet apple || { echo "Run: swiftformat apple"; exit 1; }
fi

if touches '^apple/Packages/'; then
  echo "== shared Swift"
  make test-core
fi

if touches '^push-relay/'; then
  echo "== push relay"
  make test-push
fi

if touches '^apple/'; then
  echo "== Mac and iPhone apps"
  make project
  for app in "Tally:generic/platform=macOS" "TallyMobile:generic/platform=iOS Simulator"; do
    xcodebuild build -quiet -project apple/Tally.xcodeproj -scheme "${app%%:*}" \
      -destination "${app#*:}" -derivedDataPath build/CheckData ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO
  done
fi

echo "All good."
