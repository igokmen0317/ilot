#!/bin/bash
# Joue un son dans Chrome, comme YouTube, et vérifie titre, pochette, pause et batterie du casque. CI seulement.
set -euo pipefail
[[ -n "${CI:-}" ]] || { echo "À lancer en CI seulement."; exit 1; }
cd "$(dirname "$0")/build"
source ../outils-test/commun.sh
defaults write local.ilot.app dejaLance -bool true
export ILOT_BLUETOOTH="$PWD/bluetooth.json"
cat > bluetooth.json <<'J'
{"SPBluetoothDataType":[{"device_connected":[{"Clavier":{"device_batteryLevelMain":"15%","device_minorType":"Keyboard"}},
{"AirPods Pro de Test":{"device_batteryLevelCase":"50%","device_batteryLevelLeft":"80%","device_batteryLevelRight":"75%","device_minorType":"Headphones"}}]}]}
J
mkdir -p page
python3 - <<'P'
import math, struct, wave, zlib
w = wave.open("page/son.wav", "wb"); w.setparams((1, 2, 8000, 0, "NONE", ""))
w.writeframes(b"".join(struct.pack("<h", int(3000 * math.sin(i / 3))) for i in range(8000 * 90))); w.close()
def bloc(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
image = b"".join(b"\0" + bytes([230, 60 + y // 2, 90]) * 256 for y in range(256))
open("page/pochette.png", "wb").write(b"\x89PNG\r\n\x1a\n" + bloc(b"IHDR", struct.pack(">IIBBBBB", 256, 256, 8, 2, 0, 0, 0))
                                      + bloc(b"IDAT", zlib.compress(image)) + bloc(b"IEND", b""))
P
cat > page/index.html <<'H'
<meta charset="utf-8"><title>Vidéo</title><audio id=a src=son.wav autoplay></audio><script>
navigator.mediaSession.metadata = new MediaMetadata({title: "Ma vidéo", artist: "Ma chaîne",
  artwork: [{src: "pochette.png", sizes: "256x256", type: "image/png"}]});
</script>
H
python3 -m http.server 8765 --bind 127.0.0.1 --directory page > /dev/null 2>&1 & WEB=$!
$BIN --journal > lecture.txt 2>&1 & PID=$!
trap 'kill $PID $WEB $NAV 2>/dev/null || true' EXIT
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --user-data-dir="$PWD/profil" --no-first-run \
    --no-default-browser-check --autoplay-policy=no-user-gesture-required --window-position=0,350 --window-size=600,300 \
    http://127.0.0.1:8765/ > /dev/null 2>&1 & NAV=$!
dernier() { grep "^media" lecture.txt | tail -1 | cut -d'|' -f"$1" | sed 's/^media: //;s/^ *//;s/ *$//'; }
for _ in {1..40}; do grep -q "pochette true" lecture.txt && break; sleep 0.5; done
cat lecture.txt
attend "titre" "Ma vidéo" dernier 2
attend "chaîne" "Ma chaîne" dernier 3
attend "navigateur" com.google.Chrome dernier 4
attend "pochette" "pochette true" dernier 5
attend "durée" "durée 90" dernier 6
loin; photo lecture-replie; survol; sleep 1.5; photo lecture
# Carte de gauche : de 212 à 608, commandes centrées.
./geste clic 410 168; attend "pause" pause dernier 1; photo lecture-pause
./geste clic 410 168; attend "reprise" lecture dernier 1
