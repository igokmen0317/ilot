# Notes de Pilote

## Étape 0 : ce qui arrive vraiment (26 décembre 2026, Claude Code 2.1.358)

**Testé** : le terminal, sur Linux et sur macOS 15 (machine GitHub). C'est le vrai Claude Code, en mode Manuel, mais avec un faux modèle local à la place de l'API.
**Testé aussi, à la main sur le MacBook** (macOS 27.2, vrai modèle, mode Manuel) : VS Code et l'app Claude, avec Claude Code 2.1.358. Les hooks d'Îlot étaient actifs, sauf pendant le dernier essai de l'app Claude.
**Pas vu** : `SessionEnd` et le refus avec commentaire dans l'app Claude, `StopFailure` dans VS Code et l'app Claude.

| Question | Terminal | VS Code | App Claude, onglet Code |
|---|---|---|---|
| Événements reçus | `SessionStart`, `SessionEnd`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`, `Notification`, `Stop`, `StopFailure`, `Interrupt` | les mêmes, sauf `StopFailure` (pas provoqué) | les mêmes, sauf `SessionEnd` (pas encore vu) et `StopFailure` (pas provoqué) |
| Demande visible là-bas pendant que le hook attend | oui, tout de suite | oui, tout de suite (réponse donnée 2,5 s après la demande) | oui (réponse donnée pendant l'attente ; délai d'affichage non mesuré) |
| Accepter ou refuser depuis le hook | oui | oui | oui |
| Le hook se tait | la demande reste valable là-bas | la demande reste valable là-bas : acceptée 16 s après la fin du hook de test (celui d'Îlot était actif aussi) | la demande reste valable là-bas : acceptée 19 s après la fin du hook, sans les hooks d'Îlot |
| J'**accepte** là-bas d'abord | **aucun signal** : le hook continue d'attendre. `PostToolUse` n'arrive qu'à la fin de la commande | **aucun signal**, comme le terminal (accepté dans VS Code, hooks d'Îlot actifs) | **aucun signal**, comme le terminal (vérifié sans les hooks d'Îlot, avec une commande de 6 s) |
| Je **refuse** là-bas (Non ou Échap) | le hook reçoit SIGTERM, puis `Interrupt` arrive (`reason: permission_denied`) | refus simple : comme le terminal. **Refus avec un commentaire : aucun signal**, ni SIGTERM, ni `Interrupt`, ni `PostToolUse` | refus simple : comme le terminal. Refus avec un commentaire : non testé |
| Le hook répond après moi | réponse ignorée, commande lancée une seule fois | réponse ignorée : un `allow` tardif n'annule pas un refus | réponse ignorée, commande lancée une seule fois |
| Reconnaître la source | `CLAUDE_CODE_ENTRYPOINT=cli` | `CLAUDE_CODE_ENTRYPOINT=claude-vscode` | `CLAUDE_CODE_ENTRYPOINT=claude-desktop` |

Autres cas vérifiés dans le terminal :

- **Hook tué pendant une demande** : la demande reste dans le terminal, rien ne change (Linux, à la main).
- **Terminal fermé** : le hook reçoit SIGTERM, puis `SessionEnd` arrive (Linux, à la main).
- **Claude tué net** : pas de `SessionEnd`. Le hook le voit car sa sortie est fermée.
- **Exécutable du hook absent** : Claude continue, mais affiche une erreur à chaque événement (Linux, à la main).
- **Deux commandes demandées ensemble** : la seconde demande n'arrive qu'après la première (Linux, à la main, un seul cas).
- **Questions à choix** : elles passent aussi par `PermissionRequest`, avec `tool_name: AskUserQuestion`.
- **Frappe immédiate** : Claude ignore lui aussi une touche tapée dès l'apparition de la demande.

Non vérifié : `ExitPlanMode` (mon essai n'a pas affiché de plan), les sous-agents, le mode auto, `PermissionDenied`.

Vu en plus sur le MacBook :

- **Stop dans VS Code pendant une demande** : SIGTERM, puis `Interrupt` avec `reason: stop`.
- **Refus avec commentaire** : Claude continue son tour. Le signal suivant est un `PreToolUse` ou un `Stop`, jamais lié à la demande refusée.
- **`permission_mode` peut changer en pleine session** : `default`, puis `acceptEdits` après une réponse dans l'app Claude.

## Ce que ça change pour la suite

1. **Demande déjà acceptée ailleurs.** Sans signal, Pilote afficherait une demande périmée pendant toute une commande longue. Piste à essayer à l'étape 2 : repérer le processus lancé par Claude après la demande. Dans tous les cas, `PostToolUse`, `Stop`, `Interrupt`, `SessionEnd` et une nouvelle demande de la même session la retirent.
2. **Journal.** Une demande retirée ainsi est notée « répondu ailleurs », avec un temps d'attente approximatif. Une réponse de Pilote n'est jamais présentée comme appliquée sans preuve.
3. **Ajouter `Interrupt`** aux hooks : c'est le signal d'un refus simple fait là-bas. Un refus avec commentaire n'en envoie pas : un nouveau `PreToolUse` de la même session doit aussi faire douter de la demande affichée. Il demande Claude Code 2.1.335 ou plus récent.
4. **Rapprocher les événements** : `PermissionRequest` n'a pas de `tool_use_id`. Il faut comparer la session, l'outil et son contenu.
5. **Commande installée** : `[ -x …/pilote-hook ] || exit 0; exec …/pilote-hook`. Muette si Pilote est supprimé, et `exec` fait arriver SIGTERM au bon processus.
6. **Pas de `matcher: "*"`** : la doc dit qu'il désactive le panneau latéral de `/plan`.
7. **Source** : `CLAUDE_CODE_ENTRYPOINT` n'est pas documentée pour cet usage. Valeur inconnue ou absente : « Claude Code », sans deviner.
8. **Retour à VS Code** : le lien `?session=` est documenté, mais seulement pour le dossier ouvert dans VS Code. Sinon, il ouvre une conversation vide.

## Étape 1 : PiloteCore

Fait le 27 décembre 2026, sur le MacBook. Tests : `./test-pilote.sh`.

| Fichier | Rôle |
|---|---|
| `HookEvent.swift` | Lit le JSON d'un hook et sa source |
| `PilotState.swift` | Sessions, demandes en attente, et pourquoi une demande est retirée |
| `ShellParser.swift` | Découpe une commande sans jamais l'exécuter |
| `Paths.swift` | `..`, liens symboliques, fichiers sensibles |
| `Risk.swift`, `CommandRules.swift` | Niveau de risque et raison affichée |
| `DeletionReport.swift` | Fichiers, taille, et ce que Git peut restaurer |

Mesures :

- **29 tests, 227 commandes classées** : 41 en lecture, 56 à vérifier, 130 risquées. Les captures des trois sources sont rejouées en entier.
- **Comparaison avec bash et zsh** : 3 000 commandes générées, lancées dans un bac à sable avec un faux `rm`. 1 734 l'appellent vraiment : 0 classée « lecture », 3 « à vérifier », le reste « risqué ». Les règles ont été corrigées sur ces mêmes commandes : ce n'est pas une mesure indépendante.
- **Bug trouvé par les tests au hasard** : `[[ a;` faisait tourner l'analyse sans fin. Corrigé.
- **Limite** : sur 49 vraies commandes d'une session de développement, 46 sont « à vérifier » et 3 « risquées ». C'est prudent, mais peu parlant : à revoir à l'usage.

Choix :

- **Un doute ne retire pas une demande.** Après un refus avec commentaire, aucun signal n'arrive : si Claude passe à autre chose, la demande est marquée « douteuse », puis retirée à l'événement qui le confirme.
- **Git n'est jamais lancé** : un dépôt peut choisir un programme que `git` exécute. Pilote lit `.git/index` et compare taille et date. « Restaurable » veut dire « ajouté à Git et inchangé », même sans commit. Index version 4 : « inconnu ».
- **Scripts** : `./script.sh`, `make` ou `npm test` restent « à vérifier ». Pilote ne lit pas leur contenu.
- **Pas encore fait** : bilan (étape 6).

## Étape 2 : pilote-hook et état des sessions

Fait le 27 décembre 2026, sur le MacBook (Claude Code 2.1.358). Sans boutons : la réponse se donne dans Claude.

| Fichier | Rôle |
|---|---|
| `PiloteHook/main.swift` | Lit l'événement, l'envoie à Îlot, sort avec le code 0 sans rien écrire |
| `HookMessage.swift`, `LocalSocket.swift` | Message réduit aux champs utiles, prise locale dans un dossier `0700` |
| `HookInstaller.swift`, `OrderedJSON.swift` | Aperçu, copie datée, installation et retrait dans `settings.json` |
| `Processes.swift` | Processus de Claude, et commande qu'il vient de lancer |
| `Ilot/PilotMonitor.swift` | Sessions affichées. Aucun minuteur |

Mesures de `pilote-hook` (20 essais, MacBook Air M2, limite fixée à 300 ms) :

| Îlot | En général | Au pire |
|---|---|---|
| fermé | 7 ms | 12 ms |
| ouvert | 8 ms | 9 ms |
| figé | 16 ms | 185 ms |
| figé, message de 400 Ko | 218 ms (un essai) | |
| tué | 11 ms | 96 ms |

Vérifié :

- **Vrai Claude Code dans le terminal**, avec le faux modèle local : demande, accord, refus, fin, fermeture, processus tué (`etape2/test-vrai-claude.py`).
- **VS Code et app Claude** : rejoués avec les captures de l'étape 0. Pas encore essayés en direct avec `pilote-hook`.
- **Accord donné ailleurs** : le problème du point 1 est réglé pour les commandes. macOS signale que Claude lance un processus, et Pilote y cherche le texte exact de la commande. La demande disparaît avant la fin de la commande. Cette forme (`eval '…' < /dev/null`) n'est pas documentée : si elle change, la demande reste affichée jusqu'à `PostToolUse`, comme avant.
- **`settings.json`** : après installation puis retrait, fichier d'origine à l'octet près, sur 8 présentations différentes. Un réglage changé entre-temps est gardé.

Limites :

- Îlot relancé pendant une session : elle réapparaît à son prochain événement seulement.
- Plus de 128 événements reçus pendant qu'Îlot est figé : les suivants sont perdus.
- `Interrupt` demande Claude Code 2.1.335. Avant, une session interrompue resterait « au travail ».
- Le changement d'onglet au survol et le test d'interface complet attendent la CI ou un essai à la main : ils déplacent le pointeur.
- L'ancien suivi (`ClaudeHook.swift`) est retiré, avec ses boutons « Autoriser » et « Refuser » : ils reviennent à l'étape 3. Ceux de l'app Claude (chat) n'ont pas changé.

## Étape 3 : répondre depuis l'encoche

`pilote-hook` attend maintenant la réponse, pour les demandes d'autorisation seulement. Claude affiche aussi la demande de son côté : la première réponse compte.

- **Protocole** : le hook envoie sa ligne et garde la prise ouverte. L'app confirme qu'elle est là, puis envoie un octet « oui » ou « non ». Sans confirmation 200 ms après le démarrage du hook, ou si la prise se ferme, il sort sans rien écrire.
- **Délai du hook** : 3600 s pour `PermissionRequest`, 5 s pour les autres. Les hooks de l'étape 2 sont donc à mettre à jour depuis l'onglet Claude. En attendant, une réponse donnée après 5 s n'est plus possible depuis l'îlot.
- **Accepter** : un clic ou ⌃⌘O. Risqué : maintenir une seconde, sans raccourci. **Refuser** : un clic ou ⌃⌘N. Rien ne compte pendant les 500 ms qui suivent l'affichage de la demande.
- **Contenu** : commande exacte, diff pour un fichier, défilement si c'est long. Les caractères invisibles sont montrés, et classent la demande au moins « à vérifier ».
- **Après la réponse** : « accord envoyé », et « travaille » seulement quand la commande est vue en cours.
- **Pas de réponse depuis l'îlot** : questions, plans, et demandes de plus de 1 Mo.

Ouvrir la bonne conversation, au clic sur une session ou avec « Voir… » :

| Source | Moyen | État |
|---|---|---|
| App Claude | `claude://claude.ai/epitaxy/<id>`, avec `CLAUDE_CODE_HOST_SESSION_ID`. C'est le lien que l'app donne pour ses sessions, mais il n'est pas dans la documentation | lien fabriqué vérifié, ouverture pas encore essayée |
| VS Code | ouvre le dossier, puis `vscode://anthropic.claude-code/open?session=<id>` (documenté) 0,7 s plus tard | idem |
| Terminal d'Apple | onglet retrouvé par son `/dev/ttys…`. macOS demande une autorisation la première fois | script compilé, pas encore essayé |
| iTerm2 | pareil | pas vérifié du tout : iTerm2 n'est pas installé |
| Autres terminaux, terminal intégré de VS Code | l'app seulement, pas l'onglet | |

Vérifié :

- **Vrai Claude Code dans le terminal**, faux modèle : accepté et refusé par un clic dans l'îlot, app tuée pendant une demande, réponse donnée dans le terminal (`etape3/test-vrai-claude.py`). Commande lancée 0,2 s après le clic (un essai par lancement).
- **Faux Claude** (`etape3/test-demandes.py`) : 500 ms, maintien d'une seconde, deux demandes simultanées, app figée, liens. L'app tourne en mode `--essai` : invisible, les clics vont à sa seule fenêtre.
- **Délais du hook**, 20 essais, valeur courante et pire cas : app fermée 8 et 9 ms, ouverte 10 et 22 ms, figée 220 et 227 ms, tuée 8 et 10 ms. Dans une machine très chargée, app figée : 352 ms une fois, avant de compter les 200 ms depuis le démarrage.
- **CI de GitHub** : `test-claude.sh` y tuait la machine. Il fige Îlot pendant qu'une commande orpheline se termine, et macOS envoie alors `SIGHUP` à tout le groupe de processus, programme de GitHub compris (vu sur macOS 15). Le script se relance donc dans sa propre session. Îlot figé, la limite y est de 500 ms au lieu de 300 : jusqu'à 326 ms mesurés sur ces machines.

Défaut trouvé par ces tests et corrigé : après un gel, Îlot s'arrêtait en écrivant à un hook déjà parti.

Corrigé le 27 décembre, au changement de conversation dans l'app Claude :

- Ouvrir une ancienne conversation lance Claude Code sans rien lui demander : elle n'apparaît plus dans l'îlot avant de travailler.
- L'onglet Code était suivi deux fois, par les hooks et par la lecture de l'écran. L'écran n'y est plus lu quand les hooks sont posés. Reconnu à l'adresse `/epitaxy/`, celle des liens de l'app ; pas encore vérifié sur l'app en direct.
- Animation « au travail » : 3,8 % puis 1,3 % d'un cœur (fenêtre invisible, 6 s).

Pas vérifié : VS Code et l'app Claude avec `pilote-hook` en direct, les raccourcis frappés au clavier (l'événement est simulé), VoiceOver.

## Étape 4 : journal

Fait le 30 décembre 2026.

- **En mémoire seulement**, 100 demandes au plus. Effacé quand Îlot quitte ou quand on arrête de suivre Claude Code.
- **Demandes d'autorisation seulement** : ni les questions, ni les plans, ni les demandes des autres agents de T3 Code ou de l'app Claude (conversation).
- **Issue** : « Accepté » demande une preuve (commande vue en cours, ou `PostToolUse`). Sinon « Accord envoyé ». Un refus reste en général « Refus envoyé » : Claude n'envoie rien qui le confirme.
- **Contenu gardé** : une phrase, et les 600 premiers caractères d'une commande. Jamais le contenu d'un fichier.
- **Secrets** (`Secrets.swift`) : affectations, options, en-têtes, adresses, formats de clés connus, longues suites au hasard. Un secret que rien n'annonce (`echo hunter2 | …`) n'est pas reconnu. La carte d'une demande montre toujours la commande exacte.

Vérifié : `JournalTests.swift`, et le parcours complet dans `etape3/test-demandes.py`. Pas vérifié : avec T3 Code en direct, VoiceOver.

## Îlot, socle commun

Décision du 26 décembre : Pilote n'est pas une app à part. **Îlot** porte la fenêtre de l'encoche, et **Pilote** et l'**emploi du temps** (EDT) en sont des modules.

- `PiloteCore` et `pilote-hook` restent des cibles séparées, testables sans interface.
- L'emploi du temps reprend le calendrier d'Îlot, donc Google Agenda via Réglages Système › Comptes Internet. Îlot n'ouvre toujours aucune connexion réseau.
- Pilote **remplace** le suivi de Claude Code d'Îlot (`ClaudeHook.swift`). Garder les deux poserait deux hooks et deux réponses pour une même demande. L'installation devra retirer les anciens.
- Îlot ne suit la souris (toutes les 80 ms) que s'il est ouvert ou sous le pointeur : macOS le prévient de l'entrée du pointeur. Avant le 30 décembre 2026, c'était en permanence.

## À faire sur le Mac

```sh
/usr/bin/python3 pilote/etape0/etape0.py preparer
```

Le script crée `~/pilote-etape0` et affiche quoi faire dans les trois apps. Les hooks sont dans ce projet jetable : `~/.claude/settings.json` n'est pas modifié. Si Îlot suit déjà Claude Code, décoche « Suivre Claude Code » pendant le test, sinon ses hooks s'ajoutent aux miens.

```sh
/usr/bin/python3 pilote/etape0/etape0.py bilan
/usr/bin/python3 pilote/etape0/etape0.py exporter
/usr/bin/python3 pilote/etape0/etape0.py effacer
```

`bilan` résume chaque source. `exporter` copie les JSON dans `pilote/etape0/captures`, avec ton nom d'utilisateur et tes chemins remplacés. Ce dépôt est public : relis-les avant de les publier.

Test automatique du terminal, sans compte : `pilote/etape0/test-terminal.py`. JSON déjà enregistrés pour les tests de l'étape 1 : `terminal-macos` et `terminal-linux`, dans `pilote/etape0/captures`.
