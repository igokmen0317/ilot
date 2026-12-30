# Îlot

App macOS 14+ en Swift/SwiftUI, sans dépendance. Compilation et tests : sur un Mac seulement.

## Compiler

- `./build.sh` : version release, crée `build/Ilot.app`.
- `./build.sh --install` : remplace aussi `/Applications/Ilot.app`, retire l'accès Accessibilité et lance l'app.
- `swift build` : version debug, `.build/debug/Ilot`.

## Tester

1. `./test-pilote.sh` : tests de `PiloteCore`.
2. `./build.sh`, nécessaire aux deux suivants.
3. `./test-claude.sh` : suivi de Claude Code de bout en bout, dans un dossier personnel jetable.
4. `/usr/bin/python3 -I pilote/etape3/test-demandes.py` : répondre aux demandes depuis l'îlot.

`test-app.sh`, `test-interface.sh` et `test-lecture.sh` sont réservés à la CI : ils pilotent l'écran ou changent les préférences d'Îlot. Ne pas définir `CI` pour les forcer.
