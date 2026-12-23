#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/portix-smoke.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT

xcrun swiftc \
  -parse-as-library \
  -swift-version 5 \
  -framework AppKit \
  -framework SwiftUI \
  -lsqlite3 \
  -module-cache-path "$BUILD_DIR/module-cache" \
  "$ROOT_DIR/PORTIX/Models/DeviceModels.swift" \
  "$ROOT_DIR/PORTIX/Models/RemoteConnectionModels.swift" \
  "$ROOT_DIR/PORTIX/Models/TerminalCursor.swift" \
  "$ROOT_DIR/PORTIX/Models/TerminalInput.swift" \
  "$ROOT_DIR/PORTIX/Models/TransportModels.swift" \
  "$ROOT_DIR/PORTIX/Models/TerminalScrollState.swift" \
  "$ROOT_DIR/PORTIX/Persistence/LogFolderStore.swift" \
  "$ROOT_DIR/PORTIX/Persistence/Database.swift" \
  "$ROOT_DIR/PORTIX/Sessions/SessionLogger.swift" \
  "$ROOT_DIR/PORTIX/Sessions/TerminalEmulator.swift" \
  "$ROOT_DIR/PORTIX/UI/TerminalTheme.swift" \
  "$ROOT_DIR/PORTIX/UI/TerminalTextView.swift" \
  "$ROOT_DIR/Tests/SmokeTests.swift" \
  -o "$BUILD_DIR/portix-smoke"

"$BUILD_DIR/portix-smoke"
