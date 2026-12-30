#!/bin/bash
# Tests de PiloteCore. Sans Xcode, Swift ne trouve pas seul son module de test : on lui donne le chemin.
set -euo pipefail
cd "$(dirname "$0")"

options=()
outils="$(xcode-select -p)"
[[ -n "${DEVELOPER_DIR:-}" ]] && outils="$DEVELOPER_DIR"
module="$outils/usr/lib/swift/host/plugins/testing"
[[ -d "$module" ]] && options=(-Xswiftc -plugin-path -Xswiftc "$module")
# Outils en ligne de commande seuls : Testing.framework est hors des chemins par défaut. Xcode : on n'ajoute rien.
F="$outils/Library/Developer/Frameworks"
L="$outils/Library/Developer/usr/lib"
if [[ "$outils" != *.app/Contents/Developer && -d "$F/Testing.framework" ]]; then
    options+=(-Xswiftc -F -Xswiftc "$F" -Xlinker -F -Xlinker "$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$L")
fi
swift test ${options[@]+"${options[@]}"} --filter PiloteCoreTests "$@"
