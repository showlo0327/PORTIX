#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED_DATA="${PORTIX_TRANSPORT_TEST_DERIVED_DATA:-$ROOT_DIR/build/transport-stage2-derived}"
TEST_BINARY="$(mktemp "${TMPDIR:-/tmp}/portix-transport-tests.XXXXXX")"
trap 'rm -f "$TEST_BINARY"' EXIT

if [[ "${PORTIX_TRANSPORT_SKIP_BUILD:-0}" != "1" ]]; then
  xcodebuild \
    -project "$ROOT_DIR/PORTIX.xcodeproj" \
    -scheme PORTIX \
    -configuration Debug \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$DERIVED_DATA" \
    CODE_SIGNING_ALLOWED=NO \
    build
fi

PRODUCTS_DIR="$DERIVED_DATA/Build/Products/Debug"
SOURCE_PACKAGES="$DERIVED_DATA/SourcePackages/checkouts"
GENERATED_MODULES="$DERIVED_DATA/Build/Intermediates.noindex/GeneratedModuleMaps"
LINK_LIST="$DERIVED_DATA/Build/Intermediates.noindex/PORTIX.build/Debug/PORTIX.build/Objects-normal/arm64/PORTIX.LinkFileList"

if [[ ! -f "$LINK_LIST" || ! -d "$PRODUCTS_DIR/PORTIXSSH.swiftmodule" ]]; then
  print -u2 "找不到已构建的 Debug 产物，请先完成 PORTIX Debug 构建。"
  exit 1
fi

PACKAGE_START="$(grep -n '/Products/Debug/PORTIXSSH.o' "$LINK_LIST" | head -1 | cut -d: -f1)"
PACKAGE_OBJECTS=("${(@f)$(tail -n +"$PACKAGE_START" "$LINK_LIST")}")

xcrun swiftc \
  -parse-as-library \
  -swift-version 5 \
  -target arm64-apple-macos14.0 \
  -module-cache-path "$DERIVED_DATA/ModuleCache.noindex/TransportTests" \
  -I "$PRODUCTS_DIR" \
  -F "$PRODUCTS_DIR/PackageFrameworks" \
  -Xcc -fmodule-map-file="$SOURCE_PACKAGES/swift-crypto/Sources/CCryptoBoringSSLShims/include/module.modulemap" \
  -Xcc -I"$SOURCE_PACKAGES/swift-crypto/Sources/CCryptoBoringSSLShims/include" \
  -Xcc -fmodule-map-file="$SOURCE_PACKAGES/swift-crypto/Sources/CCryptoBoringSSL/include/module.modulemap" \
  -Xcc -I"$SOURCE_PACKAGES/swift-crypto/Sources/CCryptoBoringSSL/include" \
  -Xcc -fmodule-map-file="$SOURCE_PACKAGES/Citadel/Sources/CCitadelBcrypt/include/module.modulemap" \
  -Xcc -I"$SOURCE_PACKAGES/Citadel/Sources/CCitadelBcrypt/include" \
  -Xcc -fmodule-map-file="$SOURCE_PACKAGES/swift-atomics/Sources/_AtomicsShims/include/module.modulemap" \
  -Xcc -I"$SOURCE_PACKAGES/swift-atomics/Sources/_AtomicsShims/include" \
  -Xcc -fmodule-map-file="$GENERATED_MODULES/CNIOWASI.modulemap" \
  -Xcc -fmodule-map-file="$GENERATED_MODULES/CNIOAtomics.modulemap" \
  -Xcc -fmodule-map-file="$SOURCE_PACKAGES/swift-nio/Sources/CNIOWindows/include/module.modulemap" \
  -Xcc -I"$SOURCE_PACKAGES/swift-nio/Sources/CNIOWindows/include" \
  -Xcc -fmodule-map-file="$GENERATED_MODULES/CNIODarwin.modulemap" \
  -Xcc -fmodule-map-file="$GENERATED_MODULES/CNIOLinux.modulemap" \
  -framework AppKit \
  -framework IOBluetooth \
  -framework SwiftUI \
  -lc++ \
  -lz \
  "$ROOT_DIR/PORTIX/Models/TerminalInput.swift" \
  "$ROOT_DIR/PORTIX/Models/DeviceModels.swift" \
  "$ROOT_DIR/PORTIX/Models/TerminalCursor.swift" \
  "$ROOT_DIR/PORTIX/Models/TerminalScrollState.swift" \
  "$ROOT_DIR/PORTIX/Models/TransportModels.swift" \
  "$ROOT_DIR/PORTIX/Transport/TerminalTransport.swift" \
  "$ROOT_DIR/PORTIX/Transport/BluetoothTerminalTransportAdapter.swift" \
  "$ROOT_DIR/PORTIX/Transport/SSHTerminalTransportAdapter.swift" \
  "$ROOT_DIR/PORTIX/Bluetooth/BluetoothSPPTransport.swift" \
  "$ROOT_DIR/PORTIX/Sessions/SessionLogger.swift" \
  "$ROOT_DIR/PORTIX/UI/PortixTheme.swift" \
  "$ROOT_DIR/PORTIX/UI/TerminalTheme.swift" \
  "$ROOT_DIR/PORTIX/Sessions/TerminalEmulator.swift" \
  "$ROOT_DIR/PORTIX/Sessions/TerminalSession.swift" \
  "$ROOT_DIR/Tests/TransportStage2Tests.swift" \
  "${PACKAGE_OBJECTS[@]}" \
  -o "$TEST_BINARY"

"$TEST_BINARY"
