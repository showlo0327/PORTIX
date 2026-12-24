#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/portix-local-shell.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT

xcrun swiftc \
  -parse-as-library \
  -swift-version 5 \
  -module-cache-path "$BUILD_DIR/module-cache" \
  "$ROOT_DIR/PORTIX/Models/TerminalInput.swift" \
  "$ROOT_DIR/PORTIX/Transport/TerminalTransport.swift" \
  "$ROOT_DIR/PORTIX/Transport/LocalShellTransport.swift" \
  "$ROOT_DIR/Tests/LocalShellTests.swift" \
  -o "$BUILD_DIR/portix-local-shell-tests"

"$BUILD_DIR/portix-local-shell-tests"
