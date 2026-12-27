#!/usr/bin/python3 -I
"""Vrai Claude Code dans un pseudo-terminal, réponse donnée par un clic dans la vraie app (invisible).

Faux modèle local, dossier personnel jetable, ni compte ni réseau. Lancer `./build.sh` avant.
"""
import importlib.util, os, shutil, sys, tempfile, threading, time

ICI = os.path.dirname(os.path.realpath(__file__))


def charge(nom, chemin):
    spec = importlib.util.spec_from_file_location(nom, os.path.join(ICI, chemin))
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
    return m


banc, d = charge("banc", "../etape0/test-terminal.py"), charge("demandes", "test-demandes.py")
shutil.rmtree(banc.RACINE)
banc.RACINE = os.path.realpath(tempfile.mkdtemp(prefix="p-", dir="/tmp"))
verifie = d.verifie


def fichier(s): return os.path.exists(os.path.join(s.projet, "longue.txt"))


def demande(app, s):
    s.attend("SessionStart"); time.sleep(2)
    s.envoie("LONGUE DOSSIER=%s " % s.projet)
    app.jusqua("demande=projet/Terminal/.*/true", 25); time.sleep(0.7)


def accepte(app, s):
    demande(app, s)
    debut = time.time(); app.clic(d.ACCEPTER)
    app.jusqua("sessions=travaille · Bash", 6)
    verifie("accepté dans l'îlot : commande lancée en %.1f s" % (time.time() - debut), not fichier(s))
    s.attend("PostToolUse", "longue")
    verifie("... et exécutée", fichier(s))
    app.jusqua("sessions=a fini", 10)


def refuse(app, s):
    demande(app, s); app.clic(d.REFUSER)
    app.jusqua("sessions=a fini", 10)
    verifie("refusé dans l'îlot : rien exécuté, Claude continue", not fichier(s) and not s.fiches("PostToolUse"))


def app_tuee(app, s):
    demande(app, s); app.tue(); time.sleep(1.5)
    verifie("app tuée : rien n'est décidé", not fichier(s))
    s.tape("1"); s.attend("PostToolUse", "longue")
    verifie("... et la réponse dans le terminal marche", fichier(s))


def terminal(app, s):
    demande(app, s); time.sleep(1); s.tape("1")
    app.jusqua("demande=aucune .*sessions=travaille · Bash", 6)
    verifie("répondu dans le terminal : la carte disparaît de l'îlot", True)


def lance(cas, app, s):
    try:
        cas(app, s)
    except Exception as x:
        verifie(cas.__name__, False, x)
    finally:
        s.ferme()
        if app.p.poll() is None: app.tue()


fils = []
for i, cas in enumerate((accepte, refuse, app_tuee, terminal)):
    # Les hooks sont posés avant que Claude démarre ; Session crée ensuite le reste du dossier personnel.
    origine, maison, pose = os.makedirs, os.path.join(banc.RACINE, cas.__name__, "maison"), []

    def makedirs(chemin, *a, **k):
        origine(chemin, *a, **k)
        if chemin == maison and not pose:
            pose.append(1); pose.append(d.App(maison))
    os.makedirs = makedirs
    try:
        s = banc.Session(cas.__name__, 18231 + i, 25, 3)
    finally:
        os.makedirs = origine
    fils.append(threading.Thread(target=lance, args=(cas, pose[1], s))); fils[-1].start()
for f in fils: f.join()
shutil.rmtree(banc.RACINE, ignore_errors=True)
sys.exit("%d échec(s)" % len(d.echecs) if d.echecs else 0)
