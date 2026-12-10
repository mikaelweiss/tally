#!/usr/bin/env bash
# Compiles changelogs/unreleased/<channel>/*.md into changelogs/<channel>.json,
# commits, tags <channel>-v<version>, and pushes.
set -euo pipefail

CHANNEL="${1:?usage: release.sh <macos|ios|server> <version, e.g. 0.1.0>}"
VERSION="${2:?usage: release.sh <macos|ios|server> <version, e.g. 0.1.0>}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

case "$CHANNEL" in
  macos|ios|server) ;;
  *) echo "Unknown channel: $CHANNEL (expected macos, ios, or server)" >&2; exit 1 ;;
esac

if [ "$(git -C "$ROOT_DIR" branch --show-current)" != "main" ]; then
  echo "Release from main." >&2
  exit 1
fi
if [ -n "$(git -C "$ROOT_DIR" status --porcelain)" ]; then
  echo "Commit or stash your changes first." >&2
  exit 1
fi

UNRELEASED_DIR="$ROOT_DIR/changelogs/unreleased/$CHANNEL"
OUT_JSON="$ROOT_DIR/changelogs/$CHANNEL.json"

python3 - "$UNRELEASED_DIR" "$OUT_JSON" "$VERSION" <<'PYEOF'
import glob, json, os, sys
from datetime import datetime, timezone

unreleased_dir, out_json, version = sys.argv[1:4]
type_map = {
    "added": "Added",
    "changed": "Changed",
    "deprecated": "Deprecated",
    "removed": "Removed",
    "fixed": "Fixed",
    "security": "Security",
}
generic_buckets = {
    "performance-improvements.changed.md",
    "various-bug-fixes.fixed.md",
}

files = sorted(glob.glob(os.path.join(unreleased_dir, "*.md")))
specific = []
generic = []

for path in files:
    name = os.path.basename(path)
    parts = name.split(".")
    if len(parts) < 3 or parts[-1] != "md" or parts[-2] not in type_map:
        sys.exit(f"Invalid changelog filename: {name}")
    with open(path, "r", encoding="utf-8") as f:
        desc = f.read().strip()
    if not desc:
        sys.exit(f"Empty changelog fragment: {name}")
    entry = {"type": type_map[parts[-2]], "description": desc}
    if name in generic_buckets:
        generic.append(entry)
    else:
        specific.append(entry)

with open(out_json, "r", encoding="utf-8") as f:
    data = json.load(f)

release = {
    "version": version,
    "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "changes": specific + generic,
}
data["releases"].insert(0, release)

with open(out_json, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")

for path in files:
    os.remove(path)
PYEOF

git -C "$ROOT_DIR" add "changelogs/$CHANNEL.json" "changelogs/unreleased/$CHANNEL"
git -C "$ROOT_DIR" commit -m "chore($CHANNEL): release v$VERSION"
git -C "$ROOT_DIR" tag "${CHANNEL}-v${VERSION}"
git -C "$ROOT_DIR" push origin main "${CHANNEL}-v${VERSION}"
