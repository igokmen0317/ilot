# Îlot

Une « Dynamic Island » pour Mac, avec ou sans encoche. App native Swift/SwiftUI, sans dépendance, macOS 14 ou plus récent.

![Îlot ouvert : lecture en cours, Claude Code, calendrier et étagère](docs/apercu.png)

## Installer

1. Sur cette page, cliquer sur **Code**, puis **Download ZIP**. Double-cliquer sur le fichier s'il reste en `.zip`.
2. Ouvrir **Terminal** et installer les outils Apple (une seule fois, quelques minutes). S'il répond « already installed », continuer.

   ```sh
   xcode-select --install
   ```

3. Compiler et lancer Îlot :

   ```sh
   cd ~/Downloads/ilot-main && bash build.sh --install
   ```

L'îlot s'ouvre quelques secondes en haut de l'écran. Il est compilé sur le Mac, donc sans compte développeur Apple ni avertissement de sécurité.

**Mettre à jour** : mettre l'ancien dossier `ilot-main` à la corbeille, puis refaire les étapes 1 et 3.

**Désinstaller** : décocher « Suivre Claude Code » dans le menu d'Îlot, le quitter, puis mettre `Ilot` du dossier Applications à la corbeille.

Pour quitter Îlot ou le lancer à l'ouverture de session : icône dans la barre des menus.

## Utiliser

- **Survoler l'encoche** l'ouvre ; éloigner le pointeur la referme. Survoler un onglet suffit pour en changer.
- **Musique et vidéos** : titre, pochette, avancement et commandes pour Musique, Spotify, et YouTube ou toute autre vidéo dans Chrome ou Safari. Cliquer sur le titre ramène à l'app.
- **Calendrier** : ce qui reste de la journée, après autorisation. Pour Google Agenda : Réglages Système › Comptes Internet › ajouter le compte Google et activer « Calendriers ».
- **AirPods** : batterie de l'écouteur le plus bas à côté de celle du Mac ; laisser le pointeur dessus pour le détail et le boîtier.
- **Minuteur** : 5, 15 ou 25 minutes, visible dans l'îlot replié.
- **Claude Code** : onglet terminal, puis « Activer… » : Îlot montre les lignes à ajouter à `~/.claude/settings.json` et n'écrit qu'après ton accord. Il suit les sessions du terminal, de VS Code et de l'onglet Code de l'app Claude : au travail, en attente, finies ou en erreur. Un clic ouvre la conversation (dans un terminal autre que Terminal ou iTerm2, seulement l'app). Quand Claude demande une autorisation, l'îlot s'ouvre avec la commande exacte ou les lignes modifiées : « Accepter » (⌃⌘O), « Refuser » (⌃⌘N) ou répondre là-bas. Une action risquée demande de maintenir le bouton une seconde. Les questions et les plans se règlent dans Claude. L'ouverture automatique se coupe dans le menu. Il faut Claude Code 2.1.335 ou plus récent. Une session déjà ouverte apparaît à son prochain événement, parfois seulement après l'avoir relancée.
- **App Claude** : onglet terminal, puis « Activer ». Îlot montre quand Claude écrit et prévient quand la réponse de la conversation affichée est finie, et permet d'autoriser une fois ou de refuser une action. macOS demande l'accès « Accessibilité », à redonner après chaque réinstallation. Si rien n'apparaît, choisir « Copier le diagnostic de l'app Claude » dans le menu pendant une réponse.
- **Étagère** : glisser des fichiers sur l'encoche, les reprendre plus tard. « AirDrop » envoie tout son contenu. Elle garde un lien vers le fichier, pas une copie, et se vide quand l'app quitte.
- **Presse-papiers** : 20 derniers textes copiés, en mémoire seulement. Les contenus marqués confidentiels par les gestionnaires de mots de passe sont ignorés.
- **Chargeur** : bref affichage au branchement et au débranchement.

## Vie privée

Îlot n'ouvre aucune connexion réseau. Le suivi de Claude Code ajoute des hooks à `~/.claude/settings.json` (copie datée gardée à côté). Chaque hook envoie l'événement à Îlot par une prise locale, dans un dossier réservé à ton compte. Îlot n'accepte jamais rien tout seul ; s'il est fermé ou bloqué, Claude pose sa question comme d'habitude. Tout reste en mémoire : ni prompts, ni réponses, et rien n'est écrit sur le disque. Décocher « Suivre Claude Code » dans le menu retire les hooks et rend le fichier d'origine ; le faire avant de supprimer l'app.

Un accord donné dans Claude n'est annoncé par aucun événement. Îlot regarde donc si Claude vient de lancer la commande demandée, dans la liste des processus du Mac, comme le fait `ps`.

Pour l'app Claude, Îlot lit l'adresse et le titre de la page affichée et cherche le bouton « Arrêter ». Il lit aussi le texte d'une demande d'autorisation, pour l'afficher. Il ne lit pas les messages et n'enregistre rien.

## Autorisations

La lecture en cours passe par une fonction privée de macOS (`Pont/pont.m`), sans autorisation. Si une version de macOS la bloque, Îlot se rabat sur Musique et Spotify, sans pochette, et macOS demande alors l'accès « Automatisation » au premier clic. Les versions récentes de macOS peuvent aussi demander l'accès au presse-papiers.

## Développer

`build/Ilot.app/Contents/MacOS/Ilot --demo accueil` (ou `claude`, `calendrier`, `etagere`, `presse`) ouvre l'îlot avec un contenu factice ; `--demo-encoche` simule la taille d'une encoche et `--photo image.png` enregistre une image de l'îlot. Tests : `./test-pilote.sh`, puis `./build.sh`, `./test-claude.sh` et `pilote/etape3/test-demandes.py`.
