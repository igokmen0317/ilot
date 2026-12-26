#!/usr/bin/python3 -I
"""Hook d'enregistrement de l'étape 0. Ne sert qu'au projet jetable, jamais à Pilote.

Écrit dans <dossier> un fichier par événement : le JSON reçu tel quel, les processus
parents et quelques variables d'environnement qui pourraient trahir la source.
"""
import json, os, select, signal, subprocess, sys, time

DOSSIER = sys.argv[1]
DEBUT = time.time()
# Liste fermée : l'environnement complet peut contenir des secrets.
VARIABLES = ["CLAUDE_CODE_ENTRYPOINT", "CLAUDECODE", "TERM_PROGRAM", "__CFBundleIdentifier",
             "CLAUDE_CODE_SSE_PORT", "VSCODE_PID", "VSCODE_CWD", "VSCODE_IPC_HOOK",
             "ELECTRON_RUN_AS_NODE", "TERM", "CLAUDE_PROJECT_DIR"]
# Seules ces commandes exactes reçoivent une réponse automatique.
REPONSES = {
    "touch b-accepter.txt": {"behavior": "allow"},
    "touch b-accepter.txt && sleep 6": {"behavior": "allow"},
    "touch c-refuser.txt": {"behavior": "deny", "message": "Refus de test depuis le hook."},
}
DELAI_REPONSE = float(os.environ.get("PILOTE_DELAI_REPONSE", 8))
DELAI_SILENCE = float(os.environ.get("PILOTE_DELAI_SILENCE", 40))


def ancetres():
    """Chaîne des parents. Seul le chemin de l'exécutable est gardé, pas les arguments."""
    chaine, pid = [], os.getppid()
    while pid > 1 and len(chaine) < 15:
        try:
            sortie = subprocess.run(["ps", "-o", "ppid=,comm=", "-p", str(pid)],
                                    capture_output=True, text=True, timeout=2).stdout.strip()
            parent, comm = sortie.split(None, 1)
        except Exception:
            break
        chaine.append({"pid": pid, "commande": comm})
        pid = int(parent)
    return chaine


brut = sys.stdin.buffer.read().decode("utf-8", "replace")
try:
    recu = json.loads(brut)
except ValueError:
    recu = {"json_invalide": brut}
nom = recu.get("hook_event_name", "Inconnu")
fiche = {"evenement": nom, "debut": DEBUT, "fin": None, "issue": "en attente",
         "pid": os.getpid(), "recu": recu, "parents": ancetres(),
         "environnement": {v: os.environ[v] for v in VARIABLES if v in os.environ}}
chemin = os.path.join(DOSSIER, "%.3f-%d-%s.json" % (DEBUT, os.getpid(), nom))


def ecrire(issue=None):
    if issue:
        fiche["issue"], fiche["fin"] = issue, time.time()
    with open(chemin + ".tmp", "w") as f:
        json.dump(fiche, f, ensure_ascii=False, indent=1)
    os.replace(chemin + ".tmp", chemin)


def interrompu(signum, _):
    ecrire("interrompu par " + signal.Signals(signum).name)
    os._exit(0)


for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
    signal.signal(s, interrompu)

if nom != "PermissionRequest":
    ecrire("rendu tout de suite")
    sys.exit(0)

ecrire()
commande = (recu.get("tool_input") or {}).get("command")
reponse = REPONSES.get(commande)
# Claude Code pourrait fermer notre sortie quand la réponse n'est plus attendue.
veille = select.poll()
veille.register(1, 0)
limite = DEBUT + (DELAI_REPONSE if reponse else DELAI_SILENCE)
while time.time() < limite:
    if veille.poll(100):
        ecrire("sortie fermée par Claude Code")
        sys.exit(0)
    if os.getppid() == 1:
        ecrire("orphelin : le parent a disparu")
        sys.exit(0)
if reponse:
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PermissionRequest", "decision": reponse}}))
    sys.stdout.flush()
    ecrire("réponse envoyée : " + reponse["behavior"])
else:
    ecrire("délai écoulé, aucune décision")
