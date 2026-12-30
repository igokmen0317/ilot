#!/bin/bash
# Pilote la vraie app avec de vrais clics et vérifie ses réactions. Réservé à la CI :
# déplace le pointeur, remplace le presse-papiers et efface les préférences d'Îlot.
set -euo pipefail
[[ -n "${CI:-}" ]] || { echo "À lancer en CI seulement."; exit 1; }
cd "$(dirname "$0")/build"
source ../outils-test/commun.sh
loin; defaults delete local.ilot.app 2>/dev/null || true
export HOME="$(mktemp -d /tmp/pilote.XXXXXX)"; mkdir -p "$HOME/.claude"
$BIN --claude-installer --confirmer > /dev/null
CMD=$(jq -r '.hooks.Stop[0].hooks[0].command' "$HOME/.claude/settings.json")
$BIN & PID=$!; trap 'kill $PID 2>/dev/null || true' EXIT
attend "premier lancement : ouverture" $OUVERT largeur; photo 1-premier
sleep 5
attend "puis fermeture" 150 largeur
./geste musique Playing
attend "musique : îlot élargi" 278 largeur; photo 2-musique
./geste musique Stopped
attend "musique arrêtée" 150 largeur
# À côté de l'îlot au repos, mais dans l'îlot élargi.
loin; ./geste survole 400 5; sleep 0.6; attend "pointeur à côté : reste fermé" 150 largeur
./geste musique Playing; attend "îlot élargi sous un pointeur immobile : ouverture" $OUVERT largeur
loin; attend "puis fermeture, pointeur parti" 278 largeur
./geste musique Stopped; attend "retour au repos" 150 largeur

printf un | pbcopy; sleep 1; printf deux | pbcopy; sleep 1
survol; attend "survol : ouverture" $OUVERT largeur
sleep 0.5; ./geste survole 370 16; sleep 0.5; ./geste clic 480 93
attend "onglet au survol, puis clic : copie l'ancien texte" un pbpaste; sleep 0.2; photo 3-copie
./geste clic 226 16; sleep 0.4; ./geste clic 660 136; sleep 0.4; photo 4-minuteur
loin; attend "minuteur : îlot élargi" 278 largeur
survol; sleep 1; ./geste clic 740 136; sleep 0.3; loin
attend "minuteur arrêté" 150 largeur

./geste survole 512 5; attend "réouverture" $OUVERT largeur; ./geste clic 262 16; sleep 0.5; photo 8-activation
./geste clic 298 16; sleep 0.5; photo 9-calendrier; loin; sleep 1

# Sessions de Claude Code, par le vrai pilote-hook.
hook() { printf '{"session_id":"%s","cwd":"/x/projet","tool_name":"Bash","tool_input":{"command":"npm run build"},"reason":"permission_denied","hook_event_name":"%s"}' "$1" "$2" | CLAUDE_CODE_ENTRYPOINT="${3:-cli}" /bin/sh -c "$CMD"; }
hook s1 UserPromptSubmit; attend "au travail : îlot élargi" 278 largeur
# Ce hook attend une réponse : en arrière-plan, comme dans Claude.
hook s2 PermissionRequest claude-vscode & sleep 0.8; photo 5-attente
survol; sleep 1; photo 6-claude; loin; sleep 1
hook s2 Interrupt; hook s1 Interrupt; attend "refus dans Claude : retour au repos" 150 largeur
hook s1 UserPromptSubmit; attend "nouveau prompt" 278 largeur
hook s1 Stop; sleep 0.8; photo 7-fini
attend "fin : message puis repos" 150 largeur
hook s1 SessionEnd; hook s2 SessionEnd

if lsof -nP -a -i -p $PID; then echo "ÉCHEC : connexion réseau inattendue"; exit 1; fi
kill -0 $PID; echo "ok  aucune connexion, app toujours active"; kill $PID; wait $PID 2>/dev/null || true

for m in accueil etagere claude calendrier; do
    $BIN --demo $m --demo-encoche & PID=$!; sleep 1.5; photo encoche-$m; kill $PID; wait $PID 2>/dev/null || true
done
