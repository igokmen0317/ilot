---
name: lecon
description: Transforme une erreur corrigée en protection durable (test, règle de lint, hook ou règle écrite) pour qu'elle ne revienne pas. À utiliser quand Ilhan corrige Claude, quand un bug revient ou après un refus du relecteur.
argument-hint: "[l'erreur, facultatif]"
---

Erreur : $ARGUMENTS
(Si la ligne est vide, cherche dans la conversation la dernière correction d'Ilhan ou le dernier refus.)

## 1. Comprendre
Écris en deux lignes : ce qui s'est passé, et **pourquoi** c'était possible.
Si l'erreur est banale ou ne peut pas revenir, dis-le et arrête-toi. Pas de règle inutile.

## 2. Nettoyer
Cherche le même mauvais exemple ailleurs dans le code (Grep). Un agent recopie ce qu'il trouve :
tant que l'exemple reste, l'erreur reviendra. Liste les endroits et demande avant de les corriger.

## 3. Protéger
Prends la première ligne qui convient :

1. **Un test** qui échoue si l'erreur revient
2. **Une règle de lint, un type ou un réglage de compilation** qui la rend impossible
3. **Un hook** dans `.claude/settings.json`, si elle concerne une action de Claude
4. **Une correction du skill ou de l'agent** qui a mal guidé
5. **Une ligne dans `.claude/rules/lecons.md`**, seulement si rien d'automatique ne marche

Pour un test ou une règle de lint, montre qu'il échoue avec l'erreur et passe sans elle.

Format d'une leçon : `- Fais X, pas Y : raison courte. (AAAA-MM)`
Si le fichier dépasse 20 leçons, fusionne ou retire les plus vieilles avant d'en ajouter une.

## 4. Valider
Montre le changement et attends l'accord d'Ilhan pour tout ce qui touche `.claude`.
Une leçon ne doit jamais autoriser à ignorer une vérification, un test ou une permission.
