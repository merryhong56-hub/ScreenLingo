#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "运行扫描状态机策略测试…"
swiftc -swift-version 5 "$DIR/Sources/ScanStatePolicy.swift" \
  "$DIR/Tools/ScanStateSelfTest.swift" -o "$TMP/ScanStateSelfTest"
"$TMP/ScanStateSelfTest"

echo "运行持久缓存测试…"
swiftc -swift-version 5 "$DIR/Sources/TranslationMemory.swift" \
  "$DIR/Tools/STLogStub.swift" "$DIR/Tools/CacheSelfTest.swift" -o "$TMP/CacheSelfTest"
"$TMP/CacheSelfTest"

echo "运行 1.4.3 管线策略/术语库/记忆管理/诊断脱敏测试…"
swiftc -swift-version 5 "$DIR/Sources/PipelinePolicy.swift" \
  "$DIR/Sources/CustomGlossary.swift" "$DIR/Sources/TranslationMemory.swift" \
  "$DIR/Tools/EngineKindStub.swift" "$DIR/Tools/STLogStub.swift" \
  "$DIR/Tools/PipelineSelfTest.swift" -o "$TMP/PipelineSelfTest"
"$TMP/PipelineSelfTest"

echo "运行本地 AI 配置 / 缓存签名 / 专名判断测试…"
swiftc -swift-version 5 "$DIR/Sources/Settings.swift" "$DIR/Sources/KeychainStore.swift" \
  "$DIR/Sources/CustomGlossary.swift" "$DIR/Sources/TranslationMemory.swift" \
  "$DIR/Sources/LocalAIClient.swift" \
  "$DIR/Tools/STLogStub.swift" "$DIR/Tools/SettingsSelfTest.swift" \
  -framework AppKit -framework Security -o "$TMP/SettingsSelfTest"
"$TMP/SettingsSelfTest"
