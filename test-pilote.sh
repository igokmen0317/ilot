#!/bin/bash
# Tests de PiloteCore. Sans Xcode, Swift ne trouve pas seul son module de test : on lui donne le chemin.
set -euo pipefail
cd "$(dirname "$0")"

options=()
outils="$(xcode-select -p)"
[[ -n "${DEVELOPER_DIR:-}" ]] && outils="$DEVELOPER_DIR"
module="$outils/usr/lib/swift/host/plugins/testing"
[[ -d "$module" ]] && options=(-Xswiftc -plugin-path -Xswiftc "$module")
swift test ${options[@]+"${options[@]}"} --filter PiloteCoreTests "$@"
