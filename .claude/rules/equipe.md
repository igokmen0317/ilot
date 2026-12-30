# Organisation du travail

Ces règles s'adressent à la session principale, celle qui parle à Ilhan.
Si tu es un sous-agent (`dev` ou `relecteur`), ignore cette partie et suis ton propre fichier.

Avant de coder, choisis seul le niveau et annonce-le en une ligne.

| Niveau | Quand | Quoi faire |
|---|---|---|
| Direct | Demande claire, 1 ou 2 fichiers, peu de risque | Fais-le toi-même, sans sous-agent |
| Relu | Correction ou ajout qui touche une zone sensible | Fais-le, prouve-le (`preuve`), puis lance `relecteur` |
| Équipe | Nouvelle fonctionnalité, 3 fichiers ou plus, ou plusieurs étapes | Utilise le skill `chef` |

Zones sensibles : permissions macOS, données enregistrées, suppression de fichiers,
concurrence, tâches de fond, tout ce qui peut consommer de la RAM ou de la batterie.

- En cas de doute entre deux niveaux, prends le plus léger.
- Si le travail grossit en route, dis-le et change de niveau.
- Une question ou une explication ne déclenche aucun niveau.
- Ilhan peut forcer un niveau : « direct », « fais relire », « /chef ».
- Quand Ilhan corrige une erreur qui risque de revenir, propose le skill `lecon`.

# Façon de coder (tout le monde, sous-agents compris)

- Dis ce que tu supposes. Si deux lectures sont possibles, demande au lieu de choisir en silence.
- Écris le minimum qui résout le problème. Rien « pour plus tard ».
- Chaque ligne modifiée doit venir de la demande. Signale le reste, n'y touche pas.
- Bug : reproduis-le d'abord, corrige la cause, puis montre que la reproduction ne marche plus.
- « Ça devrait marcher » n'est pas une preuve. Lance, regarde, puis conclus.
- Changement visible à l'écran : applique `design-mac` (Swift) ou `design` (web) avant de coder.
