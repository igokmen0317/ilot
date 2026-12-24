#!/bin/bash
# Pilote la vraie app avec de vrais clics et vérifie ses réactions. Réservé à la CI :
# déplace le pointeur, remplace le presse-papiers et efface les préférences d'Îlot.
set -euo pipefail
[[ -n "${CI:-}" ]] || { echo "À lancer en CI seulement."; exit 1; }
cd "$(dirname "$0")/build"
BIN=./Ilot.app/Contents/MacOS/Ilot
mkdir -p captures
cat > geste.swift <<'S'
import AppKit
let a = CommandLine.arguments
func point() -> CGPoint { CGPoint(x: Double(a[2])!, y: Double(a[3])!) }
switch a[1] {
case "va": CGWarpMouseCursorPosition(point())
case "clic":
    CGWarpMouseCursorPosition(point()); usleep(150_000)
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point(), mouseButton: .left)!.post(tap: .cghidEventTap)
        usleep(60_000)
    }
case "musique":
    DistributedNotificationCenter.default().postNotificationName(
        Notification.Name("com.apple.Music.playerInfo"), object: nil,
        userInfo: ["Player State": a[2], "Name": "Gymnopédie n° 1", "Artist": "Erik Satie"], deliverImmediately: false)
    usleep(200_000)
// Taille de la fenêtre d'Îlot : la même que celle de l'îlot visible.
default:
    let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as! [[String: Any]]
    for w in all where w["kCGWindowOwnerName"] as? String == "Îlot" || w["kCGWindowOwnerName"] as? String == "Ilot" {
        let b = w["kCGWindowBounds"] as! [String: Any]
        if (b["Width"] as! NSNumber).intValue > 100 { print("\(b["Width"]!)x\(b["Height"]!)") }
    }
}
S
swiftc geste.swift -o geste
osascript -e 'tell application "System Events" to set picture of every desktop to "/System/Library/Desktop Pictures/Solid Colors/Silver.png"' || true

photo() { screencapture -x "captures/$1.png"; }
largeur() { ./geste taille | head -1 | cut -dx -f1; }
attend() { # nom, valeur attendue, commande : réessaie 4 s
    local i v; for i in {1..20}; do v=$("${@:3}"); [[ "$v" == "$2" ]] && { echo "ok  $1"; return; }; sleep 0.2; done
    photo echec; echo "ÉCHEC $1 : « $v » au lieu de « $2 »"; exit 1
}
OUVERT=600
loin() { ./geste va 100 600; }
survol() { loin; ./geste va 512 5; }

loin; defaults delete local.ilot.app 2>/dev/null || true
export HOME="$(mktemp -d)"; mkdir -p "$HOME/.claude"
$BIN --claude-installer
$BIN & PID=$!; trap 'kill $PID 2>/dev/null || true' EXIT
attend "premier lancement : ouverture" $OUVERT largeur; photo 1-premier
sleep 5
attend "puis fermeture" 150 largeur
./geste musique Playing
attend "musique : îlot élargi" 278 largeur; photo 2-musique
./geste musique Stopped
attend "musique arrêtée" 150 largeur

printf un | pbcopy; sleep 1; printf deux | pbcopy; sleep 1
survol; attend "survol : ouverture" $OUVERT largeur
./geste clic 361 16; sleep 0.4; ./geste clic 480 93
attend "clic : copie l'ancien texte" un pbpaste; sleep 0.2; photo 3-copie
./geste clic 247 16; sleep 0.4; ./geste clic 640 126; sleep 0.4; photo 4-minuteur
loin; attend "minuteur : îlot élargi" 278 largeur
survol; sleep 1; ./geste clic 720 130; sleep 0.3; loin
attend "minuteur arrêté" 150 largeur

./geste va 512 5; attend "réouverture" $OUVERT largeur; ./geste clic 285 16; sleep 0.5; photo 8-activation; loin; sleep 1

# Claude attend, puis l'utilisateur refuse : aucun hook, seulement une marque dans le journal.
J="$HOME/journal.jsonl"; echo '{}' > "$J"
hook() { printf '{"session_id":"s1","cwd":"/x/projet","transcript_path":"%s","tool_name":"Bash","hook_event_name":"%s"}' "$J" "$1" | $BIN --claude-hook; }
hook PermissionRequest
attend "Claude attend : îlot élargi" 278 largeur; photo 5-attente
survol; sleep 1; photo 6-claude; loin; sleep 1
sleep 1; echo "{\"type\":\"user\",\"isSidechain\":false,\"timestamp\":\"$(date -u +%Y-%m-%dT%H:%M:%S).999Z\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"[Request interrupted by user for tool use]\"}]}}" >> "$J"
attend "refus détecté" 150 largeur
hook UserPromptSubmit
attend "nouveau prompt" 278 largeur
hook Stop; sleep 0.8; photo 7-fini
attend "fin : message puis repos" 150 largeur

if lsof -nP -a -i -p $PID; then echo "ÉCHEC : connexion réseau inattendue"; exit 1; fi
kill -0 $PID; echo "ok  aucune connexion, app toujours active"; kill $PID; wait $PID 2>/dev/null || true

for m in accueil etagere claude; do
    $BIN --demo $m --demo-encoche & PID=$!; sleep 1.5; photo encoche-$m; kill $PID; wait $PID 2>/dev/null || true
done
