# Plan

Tenu à jour par le chef. Une nouvelle session doit pouvoir reprendre avec ce seul fichier.
Les numéros ne sont jamais réutilisés : la tâche 7 a ses preuves dans `.preuves/7-*`.

## Objectif en cours
Une CI qui va au bout et une PR n° 1 prête à fusionner : survol corrigé, `CLAUDE.md`, tests réparés.

## Tâches
- [x] 1. `test-claude.sh` ne bloque plus la CI
  - But : la CI va jusqu'au bout au lieu de perdre la machine.
  - Fichiers : `test-claude.sh` seulement.
  - Limites : aucune vérification retirée ou assouplie, aucun changement dans `Sources/`.
  - Terminé quand : le script tourne dans son propre groupe de processus, un échec y rend toujours un code
    d'erreur, et il passe 3 fois de suite sur macOS 15 et 26, lancé comme dans la vraie CI.
  - Preuve attendue : journaux des deux jobs.
- [x] 2. `test-pilote.sh` trouve le module `Testing` sans Xcode
  - But : les tests de `PiloteCore` tournent aussi sur macOS 26 avec les outils en ligne de commande seuls.
  - Fichiers : `test-pilote.sh` seulement.
  - Limites : rien ne change quand Xcode est installé.
  - Terminé quand : tous les tests passent sur macOS 15 (Xcode) et macOS 26 (sans Xcode).
  - Preuve attendue : résumé `Test run with … passed` des deux jobs.
- [x] 4. Îlot figé : 500 ms sur GitHub, 300 ms ailleurs (à faire avant la 3)
  - But : un à-coup d'une machine GitHub ne fait plus échouer la CI.
  - Fichiers : `test-claude.sh` et `pilote/etape3/test-demandes.py`.
  - Limites : seulement les trois mesures où Îlot est figé. Rien ne change sur un Mac.
  - Terminé quand : 500 ms si `GITHUB_ACTIONS` vaut `true`, 300 ms sinon, et un dépassement échoue toujours.
  - Preuve attendue : essais des deux limites, puis journaux des deux jobs.
- [x] 3. Retirer le diagnostic et remettre la vraie CI
  - But : une PR sans rien de temporaire.
  - Fichiers : `.github/workflows/ilot.yml` (version de `main`), `diag/`, `pilote/NOTES.md` pour noter la cause du blocage.
  - Limites : même liste de tests que `main`, aucun test sauté.
  - Terminé quand : `ilot.yml` est identique à `main`, `diag/` n'existe plus, et la CI est verte sur les deux systèmes.
  - Preuve attendue : diff vide avec `main` pour `ilot.yml`, état des jobs de la PR.
<!--
- [ ] 1. Titre court
  - But :
  - Fichiers :
  - Limites :
  - Terminé quand :
  - Preuve attendue :
-->

## Décisions
<!-- date : décision, raison -->
- 30 décembre 2026 : cause du blocage de la CI. `test-claude.sh` fige Îlot (`kill -STOP`) pendant qu'une commande
  orpheline du faux Claude se termine. macOS envoie alors `SIGHUP` à tout le groupe de processus, où se trouve aussi le
  programme de GitHub, qui meurt. Vu en direct sur macOS 15. Îlot n'y est pour rien.
- 30 décembre 2026, accord d'Ilhan : Îlot figé, limite de 500 ms sur GitHub seulement. Les 300 ms y étaient dépassées de
  temps en temps (300, 307 et 326 ms sur macOS 15) alors que le hook rend la main vers 215 ms.

## Plus tard
- `NOTES.md` cite une étape 6 (bilan) sans la décrire, et aucune étape 5 : à préciser avant de les planifier.
