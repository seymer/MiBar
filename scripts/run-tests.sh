#!/usr/bin/env bash
# 运行纯逻辑核心测试（不依赖 SwiftUI / Observation 宏，可在命令行直接执行）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

OUT_DIR="$(mktemp -d)"
trap 'rm -rf "$OUT_DIR"' EXIT
BINARY="$OUT_DIR/mibar-core-tests"

xcrun swiftc -swift-version 6 \
  Shared/WidgetShared.swift \
  MiBar/Utilities/DataExtensions.swift \
  MiBar/Models/LightModels.swift \
  MiBar/Models/LampCollectionModels.swift \
  MiBar/Models/LampGroupCommands.swift \
  MiBar/Models/HotKeyShortcut.swift \
  MiBar/Models/XiaomiCloudModels.swift \
  MiBar/Models/ThermometerModels.swift \
  MiBar/Models/ThermometerHistoryModels.swift \
  MiBar/Models/MenuBarPreferences.swift \
  MiBar/Models/DelayOffReminderPolicy.swift \
  MiBar/Models/LightUsageModels.swift \
  MiBar/Models/PreferencesSyncModels.swift \
  MiBar/Models/UpdateModels.swift \
  MiBar/Services/MiIO/MiIOCrypto.swift \
  MiBar/Services/MiIO/MiIOPacket.swift \
  MiBar/Services/MiIO/DatagramTransport.swift \
  MiBar/Services/MiIO/MiIOClient.swift \
  MiBar/Services/MiIO/MiIODeviceDiscovery.swift \
  MiBar/Services/MiIO/MiIOSpecService.swift \
  MiBar/Services/MiIO/MiIODiagnostics.swift \
  MiBar/Services/Storage/ThermometerHistoryExporter.swift \
  Tests/CoreTests.swift \
  -o "$BINARY"

"$BINARY"
