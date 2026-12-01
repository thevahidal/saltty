#!/usr/bin/env bash
# Builds vendor/ghostty/macos/GhosttyKit.xcframework.
set -euo pipefail

ZIG="${ZIG:-$HOME/.local/share/zig/0.17.0/zig}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

cd "$(dirname "$0")/../vendor/ghostty"
"$ZIG" build \
  -Doptimize=ReleaseFast \
  -Demit-xcframework=true \
  -Dxcframework-target=native \
  -Demit-macos-app=false
