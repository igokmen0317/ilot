#!/bin/bash
# Vérifie le suivi de l'app Claude avec une fausse app Electron. Réservé à la CI : modifie les préférences d'Îlot.
set -euo pipefail
[[ -n "${CI:-}" ]] || { echo "À lancer en CI seulement."; exit 1; }
cd "$(dirname "$0")/build"; source ../outils-test/commun.sh; loin; cd ..
defaults write local.ilot.app appClaude -bool true
defaults write local.ilot.app dejaLance -bool true
export ILOT_APP_CLAUDE=com.github.Electron
mkdir -p build/captures; : > build/journal.txt
npx --yes electron@latest --version
./build/Ilot.app/Contents/MacOS/Ilot --journal >> build/journal.txt & PID=$!
trap 'kill $PID 2>/dev/null || true' EXIT
sleep 3; T=$(ps -o time= -p $PID | tr -d ' '); sleep 10; echo "temps processeur, repos (10 s) : $T -> $(ps -o time= -p $PID | tr -d ' ')"
npx --yes electron@latest test-app >> build/journal.txt 2> build/electron.txt & PAGE=$!
temps() { ps -o time= -p "$1" | tr -d ' '; }
mesure() { local t; t=$(temps $PID); sleep "$2"; echo "temps processeur, $1 ($2 s) : $t -> $(temps $PID)"; }
sleep 1; mesure "page ouverte sans réponse" 4
sleep 2; mesure "réponse en cours" 4
for _ in {1..60}; do grep -q "page: demande" build/journal.txt && break; sleep 0.5; done
sleep 4; cd build; survol; sleep 1; photo app-demande; ./geste clic 762 62; loin; cd ..
wait $PAGE; sleep 1
grep -E "^(page|app-claude)" build/journal.txt | tee build/vu.txt
grep "adresse" build/journal.txt || true
diff build/vu.txt - <<'F' && echo "ok  app Claude suivie"
page: début
app-claude: working Recette de crêpes
page: fin
app-claude: done Recette de crêpes
page: début
app-claude: working Recette de crêpes
page: autre conversation
app-claude: aucune
page: demande
app-claude: waiting Recette de crêpes
app-claude: réponse oui transmise
page: AUTORISÉ
app-claude: aucune
F
