#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ILO Applications S.L.
# SPDX-License-Identifier: AGPL-3.0-or-later
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
PRODUCT=LeanMemo
APP="$ROOT_DIR/dist/Lean Memo.app"
MODE="${1:-run}"
if [[ $# -gt 0 ]]; then shift; fi
case "$MODE" in
  run|--build-only|--verify|--debug|--logs|--test) ;;
  *) echo 'Usage: script/build_and_run.sh [run|--build-only|--verify|--debug|--logs|--test] [app arguments]' >&2; exit 2 ;;
esac
# The official flavour enforces the licence; anything but LEANMEMO_OFFICIAL_BUILD=1 is the community build.
# Package.swift reads the variable, and SwiftPM rebuilds the core module when it changes.
if [[ "${LEANMEMO_OFFICIAL_BUILD:-}" == 1 ]]; then
  export LEANMEMO_OFFICIAL_BUILD=1
  echo 'Flavour: official'
else
  unset LEANMEMO_OFFICIAL_BUILD
  echo 'Flavour: community'
fi
mkdir -p .cache/modules .cache/spm .cache/config .cache/security
export CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.cache/modules"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT_DIR/.cache/modules"
# With core.fsmonitor on, the Git that SwiftPM runs starts a watcher daemon that keeps SwiftPM's
# output pipe open, and `swift package resolve` then waits for it forever. Build without the watcher.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.fsmonitor GIT_CONFIG_VALUE_0=false
SPM=(--cache-path "$ROOT_DIR/.cache/spm" --config-path "$ROOT_DIR/.cache/config" --security-path "$ROOT_DIR/.cache/security")
# Restricted hosts may prohibit nesting SwiftPM's macOS sandbox. Opt out explicitly there.
if [[ "${SWIFTPM_DISABLE_SANDBOX:-0}" == 1 ]]; then SPM+=(--disable-sandbox); fi
script/build_whisper.sh
swift package "${SPM[@]}" resolve
if [[ "$MODE" == --test ]]; then swift test "${SPM[@]}" "$@"; exit; fi
swift build "${SPM[@]}" -c release --product "$PRODUCT"
swift build "${SPM[@]}" -c release --product LeanMemoWorker
python3 script/package_app.py
case "$MODE" in
  --build-only) ;;
  run) /usr/bin/open "$APP" --args "$@" ;;
  --verify) /usr/bin/open "$APP" --args "$@"; python3 script/package_app.py --running ;;
  --debug) lldb -- "$APP/Contents/MacOS/$PRODUCT" "$@" ;;
  --logs)
    /usr/bin/open "$APP" --args "$@"
    /usr/bin/log stream --info --style compact --predicate "process == '$PRODUCT'" ;;
esac
