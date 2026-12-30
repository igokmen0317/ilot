#!/usr/bin/env python3
"""Refuse de cocher une tâche de PLAN.md sans preuve à son numéro dans .preuves/.

Lancé par Claude Code avant chaque Write ou Edit. Code 2 = refus, le message est lu par Claude.
Limites : ne voit pas une modification faite par Bash, et vérifie que la preuve existe, pas
qu'elle est bonne (c'est le travail du relecteur).
"""
import json
import re
import sys
from pathlib import Path

COCHEE = re.compile(r"^\s*[-*] \[[xX]\]\s*(.*)$", re.M)
NUMERO = re.compile(r"(\d+)[.)]")


def cochees(texte):
    return [t.strip() for t in COCHEE.findall(texte)]


def main():
    appel = json.load(sys.stdin)
    entree = appel.get("tool_input") or {}
    plan = Path(entree.get("file_path") or "")
    if plan.name != "PLAN.md":
        return 0
    if not plan.is_absolute():
        plan = Path(appel.get("cwd") or ".") / plan

    avant = plan.read_text(encoding="utf-8") if plan.exists() else ""
    if "content" in entree:
        apres = entree["content"]
    else:
        ancien, nouveau = entree.get("old_string", ""), entree.get("new_string", "")
        apres = avant.replace(ancien, nouveau, -1 if entree.get("replace_all") else 1)

    deja = cochees(avant)
    manquantes = []
    for titre in cochees(apres):
        if titre in deja:
            continue
        numero = NUMERO.match(titre)
        if not numero:
            manquantes.append(f"« {titre} » n'a pas de numéro (format : - [x] 7. Titre)")
            continue
        n = numero.group(1)
        preuves = (plan.parent / ".preuves").glob(f"{n}-*")
        if not any(p.is_file() and p.stat().st_size > 0 for p in preuves):
            manquantes.append(f"tâche {n} : aucun fichier .preuves/{n}-*")

    if manquantes:
        print("Tâche non cochée, il manque une preuve.\n- " + "\n- ".join(manquantes)
              + "\nUtilise le skill preuve, ou demande à Ilhan de vérifier.", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as erreur:  # une panne du hook ne doit pas bloquer le travail
        print(f"porte-preuve : {erreur}", file=sys.stderr)
        sys.exit(0)
