---
name: textes-ui
description: Écrit ou raccourcit les textes d'interface en français (boutons, fenêtres, réglages, erreurs, écrans vides, notifications). À utiliser dès qu'un texte visible par l'utilisateur est ajouté ou modifié. Ne pas utiliser pour un README, un article ou du marketing.
argument-hint: "[écran ou fichier, facultatif]"
---

Écran : $ARGUMENTS

Le but : que la personne devine ce qui va se passer. Un texte plus court qui trompe est raté.

## Méthode
1. Lis le code derrière chaque bouton. N'invente ni délai, ni garantie, ni effet.
2. Écris les boutons d'abord : verbe + objet. « Supprimer la note », pas « OK » ni « Confirmer ».
3. Cache le reste du texte. Qu'est-ce qu'on pourrait encore mal comprendre avec le titre et les
   boutons ? Ne remets que ça.
4. Supprime ce qui décrit l'évidence (« Cliquez sur le bouton pour… »), répète le titre ou rassure
   dans le vide.

## À ne jamais couper
- **Portée** : combien d'éléments, lesquels. « Exporter les 280 clients » si ce n'est pas la sélection.
- **Conséquence** : définitif ou récupérable, et jusqu'à quand.
- **Coût, accès, permission** : ce qui est payé, partagé ou demandé, et pourquoi.
- **Erreur** : ce qui a échoué, ce qui est sauvé, quoi faire maintenant.

## Français
- Une seule forme partout : infinitif pour les boutons, vouvoiement ou tutoiement selon l'app.
- Majuscule au premier mot seulement. Espace insécable avant « : », « ? », « ! ».
- Garde les termes de macOS : Réglages, Corbeille, Éléments d'ouverture, Barre des menus.
- Prévois 0, 1 et plusieurs : « Aucun cours », « 1 cours », « 3 cours ».

Sur le code, modifie directement sans toucher au comportement ni aux clés de traduction.
En relecture seule, donne un tableau : texte actuel, proposition, raison si elle n'est pas évidente.
