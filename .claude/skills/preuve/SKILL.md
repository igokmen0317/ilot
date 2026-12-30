---
name: preuve
description: Lance l'application, essaie la fonction comme un utilisateur et garde une preuve (capture ou sortie de commande). À utiliser avant de dire qu'un changement visible ou un correctif marche, ou quand Ilhan demande de vérifier.
argument-hint: "[ce qu'il faut prouver]"
---

À prouver : $ARGUMENTS
(Si la ligne est vide, prouve le dernier changement.)

Une preuve montre le geste de l'utilisateur **et** son résultat. « L'app s'ouvre » n'en est pas une.

## 1. Préparer
1. Lis `.claude/skills/preuve/app.md` : comment lancer l'app et atteindre chaque écran.
   S'il est vide, trouve-le dans le projet, puis complète-le (un sous-agent le rapporte au chef).
2. Écris en une ligne ce qu'on doit voir si ça marche, **avant** de lancer.
3. Compile la version actuelle. Une preuve faite sur un ancien build ne vaut rien.

## 2. Essayer
Prends le moyen le plus simple qui montre le vrai comportement :

| Projet | Moyen |
|---|---|
| App Mac | Lancer le build, puis `screencapture -x -R x,y,l,h fichier.png` sur la zone de l'app |
| Page web | Le navigateur intégré ou Playwright s'il est déjà installé |
| Script, API, calcul | La commande réelle et sa sortie complète, redirigée dans un fichier |
| Performance | La mesure avant et après, avec la même commande |

- Essaie le cas normal, puis un cas limite que le changement peut casser.
- Vérifie aussi l'effet : fichier écrit, réglage gardé après relance, processus bien arrêté.
- N'arrête que ce que tu as lancé. Si une version de l'app tourne déjà, demande avant de la fermer.
- Capture la zone de l'app, pas tout l'écran : il peut y avoir des choses privées.

## 3. Garder
Range dans `.preuves/`, avec le numéro de la tâche s'il y en a un : `7-ecran.png`, `7-tests.txt`.
Ne committe pas ce dossier.

**Ouvre ensuite chaque fichier avec Read** et décris ce qu'il montre vraiment.
Une capture vide, noire ou d'un autre écran est un échec, pas une preuve.

## 4. Conclure
- **Prouvé** : ce qu'on voit, dans quel fichier
- **Échec** : ce qu'on voit à la place
- **Non vérifiable ici** : pourquoi (permission d'enregistrement d'écran, matériel, compte), et le
  geste exact qu'Ilhan doit faire. S'il confirme, note sa réponse dans `.preuves/7-ilhan.txt`.
  N'écris jamais ce fichier sans sa réponse.
