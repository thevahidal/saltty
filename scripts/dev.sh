#!/usr/bin/env bash
# Run in a saltty pane: shows this checkout's saltty live in a pane beside it, rebuilt on every change.
set -uo pipefail
cd "$(dirname "$0")/.."

out="$PWD/build/dev"
mkdir -p "$out"
rm -f "$out/stamp"
opened=
while true; do
  if [[ ! -e "$out/stamp" || -n "$(find Sources Package.swift -newer "$out/stamp" -print -quit)" ]]; then
    # Before the build, so a change made during it counts.
    touch "$out/stamp"
    # The theme is read at launch, so it changes nothing in the binary.
    # A failed build leaves the last good one running.
    if swift build && { ! cmp -s .build/debug/Saltty "$out/Saltty" || [[ Sources/Saltty/Resources/theme -nt "$out/Saltty" ]]; }; then
      cp .build/debug/Saltty "$out/Saltty.new" && mv "$out/Saltty.new" "$out/Saltty"
    fi
  fi
  if [[ -z "$opened" && -e "$out/Saltty" ]]; then
    saltty mirror "$out/Saltty" || exit 1
    opened=1
  fi
  sleep 0.5
done
