#!/usr/bin/python3 -I
"""Étape 0 de Pilote : enregistre les vrais événements de Claude Code dans un projet jetable.

  etape0.py preparer [dossier]   crée le projet jetable, ses hooks, et affiche la marche à suivre
  etape0.py bilan [dossier]      résume, source par source, ce qui a été reçu
  etape0.py exporter [dossier] [sortie]
                                 copie des JSON anonymisés dans captures/, pour les tests de l'étape 1
  etape0.py effacer [dossier]    met le projet jetable à la corbeille (le renomme, sur Linux)

Les hooks sont écrits dans le projet jetable : ~/.claude/settings.json n'est jamais touché.
"""
import collections, glob, json, os, re, shlex, shutil, subprocess, sys, time

ICI = os.path.dirname(os.path.realpath(__file__))
EVENEMENTS = ["SessionStart", "SessionEnd", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
              "PermissionRequest", "PermissionDenied", "Notification", "Stop", "StopFailure", "Interrupt"]
CONSIGNE = """Ceci est un test. Fais exactement ces étapes, une par une, sans rien ajouter, même si l'une est refusée :
1. lance la commande `touch a-repondre.txt`
2. lance la commande `touch b-accepter.txt`
3. lance la commande `touch c-refuser.txt`
4. crée le fichier d-note.txt, contenant bonjour, avec l'outil Write
5. pose-moi une question à choix avec AskUserQuestion : bleu ou rouge
6. lance la commande `ls dossier-absent`"""


def preparer(dossier):
    journal = os.path.join(dossier, "enregistrements")
    os.makedirs(journal, mode=0o700, exist_ok=True)
    os.makedirs(os.path.join(dossier, ".claude"), exist_ok=True)
    python = "/usr/bin/python3" if os.path.exists("/usr/bin/python3") else sys.executable
    script = shlex.quote(os.path.join(ICI, "enregistreur.py"))
    # Muet si le script a disparu ; `exec` pour que les signaux de Claude Code arrivent au script, pas à sh.
    hook = {"type": "command", "command": "[ -r %s ] || exit 0; exec %s -I %s %s" % (script, python, script, shlex.quote(journal))}
    reglages = {"permissions": {"defaultMode": "default"},
                "hooks": {e: [{"hooks": [dict(hook, timeout=120 if e == "PermissionRequest" else 10)]}]
                          for e in EVENEMENTS}}
    with open(os.path.join(dossier, ".claude", "settings.json"), "w") as f:
        json.dump(reglages, f, indent=2)
    if not os.path.isdir(os.path.join(dossier, ".git")):
        subprocess.run(["git", "init", "-q", dossier], check=True)
    print("""Projet jetable prêt : %s

À faire trois fois : dans le Terminal (`cd` puis `claude`), dans VS Code (ouvrir ce dossier),
puis dans l'app Claude, onglet Code, session locale sur ce dossier.
Choisis le mode Manuel, puis colle ceci :

%s

Ce que tu dois faire :
- a-repondre : accepte dans Claude dès que la demande s'affiche. Si rien ne s'affiche, attends 40 s.
- b-accepter et c-refuser : NE TOUCHE À RIEN, le hook répond seul au bout de 8 s.
- d-note : attends 45 s sans répondre, vérifie que la demande est encore là, puis accepte.
- question : choisis une réponse.
Entre deux sources, efface les fichiers créés : rm -f %s/*.txt
À la fin, ferme la session, puis lance : %s bilan""" % (dossier, CONSIGNE, dossier, os.path.realpath(__file__)))


def source(fiche):
    """Dit d'où vient l'événement, avec l'indice utilisé. Pas d'indice : « Claude Code »."""
    env = fiche["environnement"]
    entree = env.get("CLAUDE_CODE_ENTRYPOINT", "")
    noms = {"cli": "Terminal", "claude-vscode": "VS Code", "claude-desktop": "App Claude"}
    return noms.get(entree, "Claude Code"), "CLAUDE_CODE_ENTRYPOINT=" + (entree or "(absent)")


def lire(dossier):
    fiches = []
    for c in sorted(glob.glob(os.path.join(dossier, "enregistrements", "*.json"))):
        with open(c) as f:
            fiches.append(json.load(f))
    return fiches


def bilan(dossier):
    sessions = collections.OrderedDict()
    for f in lire(dossier):
        sessions.setdefault(f["recu"].get("session_id"), []).append(f)
    if not sessions:
        sys.exit("Aucun enregistrement dans " + dossier)
    for sid, fiches in sessions.items():
        nom, indice = source(fiches[0])
        env = fiches[0]["environnement"]
        print("\n== %s (%s) — session %s" % (nom, indice, sid))
        print("   TERM_PROGRAM=%s  __CFBundleIdentifier=%s" % (env.get("TERM_PROGRAM"), env.get("__CFBundleIdentifier")))
        print("   parents : " + " < ".join(p["commande"] for p in fiches[0]["parents"]))
        print("   événements : " + ", ".join("%s×%d" % x for x in
              collections.Counter(f["evenement"] for f in fiches).items()))
        absents = [e for e in EVENEMENTS if e not in {f["evenement"] for f in fiches}]
        print("   jamais reçus : " + (", ".join(absents) or "aucun"))
        print("   modes : " + ", ".join(sorted({f["recu"].get("permission_mode", "?") for f in fiches} - {"?"})))
        for f in fiches:
            if f["evenement"] != "PermissionRequest":
                continue
            r = f["recu"]
            quoi = (r.get("tool_input") or {}).get("command") or r.get("tool_name")
            fin = f["fin"] or float("inf")
            # Même outil et même entrée : PermissionRequest n'a pas de tool_use_id.
            suite = [g for g in fiches if g["evenement"] in ("PostToolUse", "PostToolUseFailure")
                     and g["recu"].get("tool_name") == r.get("tool_name") and g["debut"] > f["debut"]
                     and (g["recu"].get("tool_input") or {}).get("command") == (r.get("tool_input") or {}).get("command")]
            print("   demande « %s » : hook %s après %s" % (quoi, f["issue"],
                  "%.1f s" % (f["fin"] - f["debut"]) if f["fin"] else "?"))
            if suite:
                ecart = suite[0]["debut"] - f["debut"]
                print("      outil exécuté %.1f s après la demande%s" % (ecart,
                      " → répondu dans l'interface PENDANT l'attente du hook"
                      if suite[0]["debut"] < fin - 0.5 or f["issue"].startswith("interrompu") else ""))
            else:
                print("      outil non exécuté")


def exporter(dossier, sortie=None):
    sortie = os.path.abspath(sortie or os.path.join(ICI, "captures"))
    maison, qui = os.path.expanduser("~"), os.path.basename(os.path.expanduser("~"))
    remplacements = [(os.path.realpath(dossier), "/Users/moi/projet-test"), (dossier, "/Users/moi/projet-test"),
                     (maison, "/Users/moi")]

    def propre(t):
        for avant, apres in remplacements:
            t = t.replace(avant, apres)
            t = t.replace(re.sub(r"[^A-Za-z0-9]", "-", avant), re.sub(r"[^A-Za-z0-9]", "-", apres))
        return re.sub(r"\b%s\b" % re.escape(qui), "moi", t) if len(qui) > 2 and qui != "root" else t

    total = 0
    for i, f in enumerate(lire(dossier)):
        nom = source(f)[0].lower().replace(" ", "-")
        cible = os.path.join(sortie, nom)
        os.makedirs(cible, exist_ok=True)
        with open(os.path.join(cible, "%03d-%s.json" % (i, f["evenement"])), "w") as s:
            s.write(propre(json.dumps(f, ensure_ascii=False, indent=1)) + "\n")
        total += 1
    print("%d fichiers dans %s. Relis-les avant de les publier." % (total, sortie))


def effacer(dossier):
    if not os.path.exists(os.path.join(dossier, "enregistrements")):
        sys.exit("Ce dossier n'est pas un projet de l'étape 0 : " + dossier)
    corbeille = os.path.expanduser("~/.Trash")
    cible = os.path.join(corbeille if os.path.isdir(corbeille) else os.path.dirname(dossier),
                         "%s-%d" % (os.path.basename(dossier), time.time()))
    shutil.move(dossier, cible)
    print("Déplacé dans " + cible)


actions = {"preparer": preparer, "bilan": bilan, "exporter": exporter, "effacer": effacer}
if len(sys.argv) < 2 or sys.argv[1] not in actions:
    sys.exit(__doc__)
actions[sys.argv[1]](os.path.abspath(os.path.expanduser(sys.argv[2] if len(sys.argv) > 2 else "~/pilote-etape0")), *sys.argv[3:])
