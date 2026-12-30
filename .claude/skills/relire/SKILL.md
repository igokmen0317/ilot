---
name: relire
description: Lance une relecture indépendante des changements en cours ou d'une branche.
argument-hint: "[branche, facultatif]"
disable-model-invocation: true
context: fork
agent: relecteur
---

Relis ce travail : $ARGUMENTS

Si rien n'est précisé, relis les changements non committés (`git diff HEAD` et les nouveaux
fichiers listés par `git status`). S'il n'y en a pas, relis le dernier commit (`git show HEAD`).

Aucun critère ne t'est donné : déduis l'intention du code et des messages de commit, et écris-la
juste après le verdict. Ne refuse pas pour l'absence de preuve dans `.preuves/` : signale
simplement ce qui reste à essayer.
