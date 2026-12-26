#!/bin/bash
# Pilote la vraie app avec de vrais clics et vérifie ses réactions. Réservé à la CI :
# déplace le pointeur, remplace le presse-papiers et efface les préférences d'Îlot.
set -euo pipefail
[[ -n "${CI:-}" ]] || { echo "À lancer en CI seulement."; exit 1; }
cd "$(dirname "$0")/build"
source ../outils-test/commun.sh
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
./geste clic 370 16; sleep 0.4; ./geste clic 480 93
attend "clic : copie l'ancien texte" un pbpaste; sleep 0.2; photo 3-copie
./geste clic 226 16; sleep 0.4; ./geste clic 660 136; sleep 0.4; photo 4-minuteur
loin; attend "minuteur : îlot élargi" 278 largeur
survol; sleep 1; ./geste clic 740 136; sleep 0.3; loin
attend "minuteur arrêté" 150 largeur

./geste va 512 5; attend "réouverture" $OUVERT largeur; ./geste clic 262 16; sleep 0.5; photo 8-activation
./geste clic 298 16; sleep 0.5; photo 9-calendrier; loin; sleep 1

# Claude attend, puis l'utilisateur refuse : aucun hook, seulement une marque dans le journal.
J="$HOME/journal.jsonl"; echo '{}' > "$J"
hook() { printf '{"session_id":"s1","cwd":"/x/projet","transcript_path":"%s","tool_name":"Bash","tool_input":{"command":"npm run build"},"hook_event_name":"%s"}' "$J" "$1" | $BIN --claude-hook; }
hook PermissionRequest > /dev/null &
attend "Claude attend : îlot élargi" 278 largeur; photo 5-attente
survol; sleep 1; photo 6-claude; loin; sleep 1
sleep 1; echo "{\"type\":\"user\",\"isSidechain\":false,\"timestamp\":\"$(date -u +%Y-%m-%dT%H:%M:%S).999Z\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\"[Request interrupted by user for tool use]\"}]}}" >> "$J"
attend "refus détecté" 150 largeur
hook UserPromptSubmit
attend "nouveau prompt" 278 largeur
hook Stop; sleep 0.8; photo 7-fini
attend "fin : message puis repos" 150 largeur

# Réponse depuis l'îlot, par de vrais clics.
demande() { # nom, x du bouton, réponse attendue
    hook UserPromptSubmit; hook PermissionRequest > reponse.txt & local h=$!
    sleep 1; survol; sleep 0.8; photo "$1"; ./geste clic "$2" 62; loin
    for _ in {1..20}; do kill -0 $h 2>/dev/null || break; sleep 0.2; done
    attend "$1" "$3" jq -r .hookSpecificOutput.decision.behavior reponse.txt
}
demande a-autoriser 762 allow
demande b-refuser 678 deny
attend "aucune demande ne traîne" 0 sh -c 'ls "$HOME/Library/Application Support/Ilot/claude/demandes" | wc -l | tr -d " "'
hook SessionEnd

if lsof -nP -a -i -p $PID; then echo "ÉCHEC : connexion réseau inattendue"; exit 1; fi
kill -0 $PID; echo "ok  aucune connexion, app toujours active"; kill $PID; wait $PID 2>/dev/null || true

for m in accueil etagere claude calendrier; do
    $BIN --demo $m --demo-encoche & PID=$!; sleep 1.5; photo encoche-$m; kill $PID; wait $PID 2>/dev/null || true
done
