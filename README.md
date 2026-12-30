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
- **Journal** : onglet terminal, puis « Voir » à la ligne « Journal ». Il montre les 100 dernières demandes d'autorisation de Claude Code et leur issue : acceptée, refusée ou réglée ailleurs. « Accord envoyé » veut dire qu'Îlot n'a pas vu la commande se lancer. Un clic rouvre la conversation.
- **App Claude** : onglet terminal, puis « Activer ». Îlot montre quand Claude écrit et prévient quand la réponse de la conversation affichée est finie, et permet d'autoriser une fois ou de refuser une action. macOS demande l'accès « Accessibilité », à redonner après chaque réinstallation. Si rien n'apparaît, choisir « Copier le diagnostic de l'app Claude » dans le menu pendant une réponse.
- **T3 Code** : onglet terminal, puis « Activer » (ou « Suivre T3 Code » dans le menu). Îlot montre les fils qui travaillent, attendent une réponse ou ont fini depuis moins de 30 minutes, quel que soit l'agent. Un clic ouvre T3 Code. Si « Claude Code » est aussi activé, les demandes d'un fil Claude s'affichent et se règlent dans l'îlot ; pour les autres agents, il faut répondre dans T3 Code.
- **Alerte mémoire** : quand macOS manque de mémoire, « RAM » s'affiche en jaune quelques secondes, ou reste en rouge si c'est critique. Dans l'îlot ouvert, le bouton « RAM » montre les 3 apps les plus gourmandes ; Îlot n'en ferme jamais. Safari est sous-estimé : macOS range ses pages à part. Se désactive dans le menu.
- **Étagère** : glisser des fichiers sur l'encoche, les reprendre plus tard. « AirDrop » envoie tout son contenu. Elle garde un lien vers le fichier, pas une copie, et se vide quand l'app quitte.
- **Presse-papiers** : 20 derniers textes copiés, en mémoire seulement. Les contenus marqués confidentiels par les gestionnaires de mots de passe sont ignorés.
- **Chargeur** : bref affichage au branchement et au débranchement.

## Vie privée

Îlot n'ouvre aucune connexion réseau. Le suivi de Claude Code ajoute des hooks à `~/.claude/settings.json` (copie datée gardée à côté). Chaque hook envoie l'événement à Îlot par une prise locale, dans un dossier réservé à ton compte. Îlot n'accepte jamais rien tout seul ; s'il est fermé ou bloqué, Claude pose sa question comme d'habitude. Tout reste en mémoire : ni prompts, ni réponses, et rien n'est écrit sur le disque. Le journal garde le début des commandes, jamais le contenu des fichiers. Il cache les mots de passe et les clés qu'il reconnaît, mais peut en manquer. Il s'efface quand Îlot quitte ou avec « Effacer ». Décocher « Suivre Claude Code » dans le menu retire les hooks et rend le fichier d'origine ; le faire avant de supprimer l'app.

Un accord donné dans Claude n'est annoncé par aucun événement. Îlot regarde donc si Claude vient de lancer la commande demandée, dans la liste des processus du Mac, comme le fait `ps`.

Pour l'app Claude, Îlot lit l'adresse et le titre de la page affichée et cherche le bouton « Arrêter ». Il lit aussi le texte d'une demande d'autorisation, pour l'afficher. Il ne lit pas les messages et n'enregistre rien.

Pour T3 Code, Îlot lit une fois activé la base locale `~/.t3/userdata/statev2.sqlite`, sans rien y écrire : titres, états, dates et identifiants des fils, jamais les messages.

## Autorisations

La lecture en cours passe par une fonction privée de macOS (`Pont/pont.m`), sans autorisation. Si une version de macOS la bloque, Îlot se rabat sur Musique et Spotify, sans pochette, et macOS demande alors l'accès « Automatisation » au premier clic. Les versions récentes de macOS peuvent aussi demander l'accès au presse-papiers.

## Développer

`build/Ilot.app/Contents/MacOS/Ilot --demo accueil` (ou `claude`, `calendrier`, `etagere`, `presse`, `memoire`) ouvre l'îlot avec un contenu factice ; `--demo-encoche` simule la taille d'une encoche et `--photo image.png` enregistre une image de l'îlot. En debug seulement (`swift build`), le menu « Simuler la mémoire », ou `.build/debug/Ilot --simuler-memoire elevee` (`normale`, `critique`), remplace les événements de macOS. `ILOT_T3=chemin.sqlite` fait lire une autre base T3 Code. Tests : `./test-pilote.sh`, puis `./build.sh`, `./test-claude.sh` et `pilote/etape3/test-demandes.py`.
