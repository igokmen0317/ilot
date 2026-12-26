# Notes de Pilote

## Étape 0 : ce qui arrive vraiment (26 décembre 2026, Claude Code 2.1.358)

**Testé** : le terminal, sur Linux et sur macOS 15 (machine GitHub). C'est le vrai Claude Code, en mode Manuel, mais avec un faux modèle local à la place de l'API.
**Pas encore testé** : VS Code, l'app Claude, et ton MacBook. Il faut ton Mac : voir « À faire sur le Mac ».

| Question | Terminal | VS Code | App Claude, onglet Code |
|---|---|---|---|
| Événements reçus | `SessionStart`, `SessionEnd`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`, `Notification`, `Stop`, `StopFailure`, `Interrupt` | à tester | à tester |
| Demande visible là-bas pendant que le hook attend | oui, tout de suite | à tester (la doc l'annonce) | à tester (la doc l'annonce) |
| Accepter ou refuser depuis le hook | oui | à tester | à tester |
| Le hook se tait | la demande reste valable là-bas | à tester | à tester |
| J'**accepte** là-bas d'abord | **aucun signal** : le hook continue d'attendre. `PostToolUse` n'arrive qu'à la fin de la commande | à tester | à tester |
| Je **refuse** là-bas (Non ou Échap) | le hook reçoit SIGTERM, puis `Interrupt` arrive (`reason: permission_denied`) | à tester | à tester |
| Le hook répond après moi | réponse ignorée, commande lancée une seule fois | à tester | à tester |
| Reconnaître la source | `CLAUDE_CODE_ENTRYPOINT=cli` | à relever (`claude-vscode` attendu) | à relever (`claude-desktop` attendu) |

Autres cas vérifiés dans le terminal :

- **Hook tué pendant une demande** : la demande reste dans le terminal, rien ne change (Linux, à la main).
- **Terminal fermé** : le hook reçoit SIGTERM, puis `SessionEnd` arrive (Linux, à la main).
- **Claude tué net** : pas de `SessionEnd`. Le hook le voit car sa sortie est fermée.
- **Exécutable du hook absent** : Claude continue, mais affiche une erreur à chaque événement (Linux, à la main).
- **Deux commandes demandées ensemble** : la seconde demande n'arrive qu'après la première (Linux, à la main, un seul cas).
- **Questions à choix** : elles passent aussi par `PermissionRequest`, avec `tool_name: AskUserQuestion`.
- **Frappe immédiate** : Claude ignore lui aussi une touche tapée dès l'apparition de la demande.

Non vérifié : `ExitPlanMode` (mon essai n'a pas affiché de plan), les sous-agents, le mode auto, `PermissionDenied`.

## Ce que ça change pour la suite

1. **Demande déjà acceptée ailleurs.** Sans signal, Pilote afficherait une demande périmée pendant toute une commande longue. Piste à essayer à l'étape 2 : repérer le processus lancé par Claude après la demande. Dans tous les cas, `PostToolUse`, `Stop`, `Interrupt`, `SessionEnd` et une nouvelle demande de la même session la retirent.
2. **Journal.** Une demande retirée ainsi est notée « répondu ailleurs », avec un temps d'attente approximatif. Une réponse de Pilote n'est jamais présentée comme appliquée sans preuve.
3. **Ajouter `Interrupt`** aux hooks : c'est le signal d'un refus fait là-bas. Il demande Claude Code 2.1.335 ou plus récent.
4. **Rapprocher les événements** : `PermissionRequest` n'a pas de `tool_use_id`. Il faut comparer la session, l'outil et son contenu.
5. **Commande installée** : `[ -x …/pilote-hook ] || exit 0; exec …/pilote-hook`. Muette si Pilote est supprimé, et `exec` fait arriver SIGTERM au bon processus.
6. **Pas de `matcher: "*"`** : la doc dit qu'il désactive le panneau latéral de `/plan`.
7. **Source** : `CLAUDE_CODE_ENTRYPOINT` n'est pas documentée pour cet usage. Valeur inconnue ou absente : « Claude Code », sans deviner.
8. **Retour à VS Code** : le lien `?session=` est documenté, mais seulement pour le dossier ouvert dans VS Code. Sinon, il ouvre une conversation vide.

## Îlot, socle commun

Décision du 26 décembre : Pilote n'est pas une app à part. **Îlot** porte la fenêtre de l'encoche, et **Pilote** et l'**emploi du temps** (EDT) en sont des modules.

- `PiloteCore` et `pilote-hook` restent des cibles séparées, testables sans interface.
- L'emploi du temps reprend le calendrier d'Îlot, donc Google Agenda via Réglages Système › Comptes Internet. Îlot n'ouvre toujours aucune connexion réseau.
- Pilote **remplace** le suivi de Claude Code d'Îlot (`ClaudeHook.swift`). Garder les deux poserait deux hooks et deux réponses pour une même demande. L'installation devra retirer les anciens.
- Îlot vérifie la souris toutes les 80 ms en permanence. C'est contraire à « aucune session : aucun minuteur » : à remplacer par un suivi du survol.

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
