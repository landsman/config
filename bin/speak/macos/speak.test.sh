#!/usr/bin/env bash
# Runs speak.swift's selftest: paragraph splitting, where the audio goes, and
# that an unknown voice is refused rather than quietly swapped for another.
# The speaking itself needs the macOS speech stack and is tried by hand.
# Skipped where there is no Swift (Linux, Windows); CI's macOS job runs it.
set -euo pipefail
dir="$(cd "$(dirname "$0")" && pwd)"
if [ "$(uname -s)" != Darwin ] || ! command -v swift >/dev/null; then
  echo "skipped: speak.swift needs macOS and Swift"
  exit 0
fi
swift "$dir/speak.swift" selftest
