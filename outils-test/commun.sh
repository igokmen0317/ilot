# Commun aux tests d'interface. À charger depuis build/. Déplace le pointeur : CI seulement.
BIN=./Ilot.app/Contents/MacOS/Ilot
mkdir -p captures
swiftc ../outils-test/geste.swift -o geste
osascript -e 'tell application "System Events" to set picture of every desktop to "/System/Library/Desktop Pictures/Solid Colors/Silver.png"' || true

photo() { screencapture -x "captures/$1.png"; }
largeur() { ./geste taille | head -1 | cut -dx -f1; }
attend() { # nom, valeur attendue, commande : réessaie 4 s
    local i v; for i in {1..20}; do v=$("${@:3}" 2>/dev/null || true); [[ "$v" == "$2" ]] && { echo "ok  $1"; return; }; sleep 0.2; done
    photo echec; echo "ÉCHEC $1 : « $v » au lieu de « $2 »"; exit 1
}
OUVERT=640
loin() { ./geste va 100 600; }
# Un vrai mouvement : macOS ne signale pas toujours un pointeur téléporté.
survol() { loin; ./geste survole 512 5; }
