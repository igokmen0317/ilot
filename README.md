# Îlot

Une « Dynamic Island » pour Mac, avec ou sans encoche. App native Swift/SwiftUI, sans dépendance, macOS 14 ou plus récent.

![Îlot ouvert : accueil, Claude Code, étagère et presse-papiers](docs/apercu.png)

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

- **Survoler l'encoche** l'ouvre ; éloigner le pointeur la referme.
- **Musique** : titre en cours et commandes pour Musique et Spotify. Si le lecteur tournait déjà avant Îlot, cliquer sur « Afficher le titre en cours ».
- **Minuteur** : 5, 15 ou 25 minutes, visible dans l'îlot replié.
- **Claude Code** : onglet terminal, puis « Activer ». Îlot montre les sessions qui travaillent, attendent une réponse ou ont fini ; un clic ramène au terminal. Seules les sessions lancées sur ce Mac sont suivies, et une session déjà ouverte doit parfois être relancée.
- **App Claude** : onglet terminal, puis « Activer ». Îlot montre quand Claude écrit et prévient quand la réponse de la conversation affichée est finie. macOS demande l'accès « Accessibilité », à redonner après chaque réinstallation. Si rien n'apparaît, choisir « Copier le diagnostic de l'app Claude » dans le menu pendant une réponse.
- **Étagère** : glisser des fichiers sur l'encoche, les reprendre plus tard. Elle garde un lien vers le fichier, pas une copie, et se vide quand l'app quitte.
- **Presse-papiers** : 20 derniers textes copiés, en mémoire seulement. Les contenus marqués confidentiels par les gestionnaires de mots de passe sont ignorés.
- **Volume et chargeur** : bref affichage à chaque changement. L'indicateur de volume de macOS reste présent.

## Vie privée

Îlot n'ouvre aucune connexion réseau. Le suivi de Claude Code ajoute des hooks à `~/.claude/settings.json` (original copié dans `settings.json.avant-ilot`) et range l'état des sessions dans `~/Library/Application Support/Ilot/claude` : nom du dossier, état, outil en cours, horaires, processus, app du terminal et chemin du journal de la session. Ni prompts, ni commandes, ni réponses. Décocher « Suivre Claude Code » dans le menu retire les hooks et ces fichiers ; le faire avant de supprimer l'app.

Pour repérer une interruption, Îlot lit sur place la fin du journal que Claude Code garde déjà dans `~/.claude`, sans rien en copier. Un Échap avant le premier mot de réponse n'y laisse aucune trace : la session passe alors « au repos » après 3 minutes.

Pour l'app Claude, Îlot lit l'adresse et le titre de la page affichée et cherche le bouton « Arrêter ». Il ne lit pas les messages et n'enregistre rien.

## Autorisations

macOS demande l'accès « Automatisation » au premier clic sur une commande de lecture. Les versions récentes de macOS peuvent aussi demander l'accès au presse-papiers.

## Développer

`build/Ilot.app/Contents/MacOS/Ilot --demo accueil` (ou `claude`, `etagere`, `presse`) ouvre l'îlot avec un contenu factice ; `--demo-encoche` simule la taille d'une encoche.
