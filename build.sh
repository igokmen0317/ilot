#!/bin/bash
# Compile Îlot et crée build/Ilot.app. Avec --install : copie dans /Applications et lance.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --product Ilot
swift build -c release --product pilote-hook
APP=build/Ilot.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
BIN="$(swift build -c release --show-bin-path)"
cp "$BIN/Ilot" "$BIN/pilote-hook" "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
# arm64e : l'architecture du perl de macOS, qui charge cette bibliothèque.
clang -dynamiclib -fobjc-arc -fvisibility=hidden -framework Foundation -mmacosx-version-min=14.0 \
    -arch arm64 -arch arm64e -arch x86_64 Pont/pont.m -o "$APP/Contents/Resources/pont.dylib"
codesign --force --sign - "$APP/Contents/Resources/pont.dylib"
codesign --force --sign - "$APP/Contents/MacOS/pilote-hook"
codesign --force --sign - "$APP"
echo "OK : $PWD/$APP"

if [[ "${1:-}" == "--install" ]]; then
    # Attend la fermeture de l'ancienne version, sinon macOS refuse parfois de lancer la nouvelle.
    pkill -x Ilot || true
    for _ in {1..30}; do pgrep -x Ilot > /dev/null || break; sleep 0.1; done
    rm -rf /Applications/Ilot.app
    cp -R "$APP" /Applications/
    # L'autorisation Accessibilité est liée à la version compilée : on retire l'ancienne, devenue muette.
    tccutil reset Accessibility local.ilot.app > /dev/null 2>&1 || true
    open /Applications/Ilot.app
    echo "Installé dans /Applications et lancé."
fi
