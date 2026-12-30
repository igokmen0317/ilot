# Carte de l'application

Rempli au fil des preuves. Court et exact : corrige ce qui n'est plus vrai.

## Lancer
- Compiler : `./build.sh`, qui recrée `build/Ilot.app` à partir du code actuel. Sur un Mac seulement.
- Lancer : `build/Ilot.app/Contents/MacOS/Ilot`, avec les options ci-dessous.
- Build à jour : `./build.sh` finit par « OK : … », et aucun fichier de `Sources/` n'a changé depuis.
- Ne pas utiliser `./build.sh --install` pour une preuve : il remplace et relance l'app d'Ilhan.

## Écrans et fonctions

### Un onglet, avec des données factices
- Y aller : `build/Ilot.app/Contents/MacOS/Ilot --demo claude --photo .preuves/7-claude.png`
  - onglets : `accueil`, `claude`, `calendrier`, `etagere`, `presse`, `memoire`
  - `--demo-encoche` en plus : simule la taille d'une encoche
- On doit voir : l'îlot ouvert sur l'onglet demandé. L'image est écrite, puis l'app se ferme seule.
- Pièges :
  - `--photo` ne marche qu'avec `--demo`, et n'a pas besoin de `screencapture`.
  - Créer `.preuves/` avant : si le dossier manque, l'image n'est pas écrite et rien ne le dit.
  - Prouve la mise en page, pas le vrai suivi de Claude, du calendrier ou de la musique.

### Alerte mémoire
- Y aller : `swift build`, puis `.build/debug/Ilot --simuler-memoire elevee` (ou `normale`, `critique`)
- On doit voir : « RAM » en jaune quelques secondes (`elevee`), ou en rouge tant que ça dure (`critique`).
- Pièges :
  - En debug seulement : le build de `./build.sh` ignore cette option sans le dire.
  - L'app reste ouverte : arrêter seulement celle qu'on a lancée.

### Demandes, questions et plans de Claude Code
- Y aller : `./build.sh`, puis `/usr/bin/python3 -I pilote/etape3/test-demandes.py`
- On doit voir : une ligne « ok » par vérification, et aucun « ÉCHEC ».
- Pièges : Claude est simulé et l'îlot invisible. Ce n'est pas une preuve visuelle.

## Non automatisable
- Autorisations de macOS : Accessibilité (app Claude), Calendrier, Automatisation.
- Matériel : AirPods, chargeur, vraie encoche.
- VS Code, app Claude et T3 Code en direct.
