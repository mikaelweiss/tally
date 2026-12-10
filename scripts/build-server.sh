#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SERVER_DIR="$ROOT_DIR/server"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/apple/macOS/Tally/Resources/Binaries}"
VERSION="${TALLY_VERSION:-0.1.0-dev}"

mkdir -p "$OUT_DIR"

targets=(
  "darwin arm64"
  "darwin amd64"
  "linux amd64"
  "linux arm64"
)

for target in "${targets[@]}"; do
  read -r goos goarch <<< "$target"
  out="$OUT_DIR/tally-server-${goos}-${goarch}"
  echo "Building $out (version $VERSION)..."
  (
    cd "$SERVER_DIR"
    CGO_ENABLED=0 GOOS="$goos" GOARCH="$goarch" \
      go build -trimpath -ldflags "-s -w -X main.version=${VERSION}" \
      -o "$out" ./cmd/tally-server
  )
done

echo "Built all tally-server binaries in $OUT_DIR"
