#!/usr/bin/python3 -I
"""Vrai Claude Code dans un pseudo-terminal, vrai `pilote-hook`, vrai récepteur d'Îlot.

Comme à l'étape 0 : faux modèle local, dossier personnel jetable, ni compte ni réseau.
Lancer `./build.sh` avant.
"""
import importlib.util, os, shutil, signal, subprocess, sys, tempfile, threading, time

ICI = os.path.dirname(os.path.realpath(__file__))
ILOT = os.path.join(ICI, "../../build/Ilot.app/Contents/MacOS/Ilot")
spec = importlib.util.spec_from_file_location("banc", os.path.join(ICI, "../etape0/test-terminal.py"))
banc = importlib.util.module_from_spec(spec); spec.loader.exec_module(banc)
shutil.rmtree(banc.RACINE)
# Chemin court : une prise locale est limitée à 103 caractères.
banc.RACINE = os.path.realpath(tempfile.mkdtemp(prefix="p-", dir="/tmp"))


class Essai:
    def __init__(self, nom, port):
        maison = os.path.join(banc.RACINE, nom, "maison")
        self.journal = os.path.join(banc.RACINE, nom + ".txt")
        # Les hooks sont posés avant que Claude démarre, dans son dossier personnel jetable.
        installe = threading.Event()
        origine = os.makedirs
        def makedirs(chemin, *a, **k):
            origine(chemin, *a, **k)
            if chemin == maison and not installe.is_set():
                installe.set()
                env = dict(os.environ, HOME=maison)
                subprocess.run([ILOT, "--claude-installer", "--confirmer"], env=env, check=True, stdout=subprocess.DEVNULL)
                self.app = subprocess.Popen([ILOT, "--pilote-seul"], env=env, stdout=open(self.journal, "w"))
        os.makedirs = makedirs
        try:
            self.s = banc.Session(nom, port, 25, 3)
        finally:
            os.makedirs = origine

    def lignes(self):
        with open(self.journal) as f:
            return f.read().splitlines()

    def attend(self, nom, texte, delai=15):
        fin = time.time() + delai
        while time.time() < fin:
            if self.lignes() and texte in self.lignes()[-1]:
                return banc.verifie(nom, True)
            time.sleep(0.05)
        banc.verifie(nom, False, self.lignes()[-5:])

    def demande(self):
        self.s.attend("SessionStart"); time.sleep(2)
        self.s.envoie("LONGUE DOSSIER=%s " % self.s.projet)
        self.s.demande("longue")
        self.attend("demande affichée", "| projet | Terminal | waiting | demande ton accord · Bash")

    def ferme(self):
        self.s.ferme(); self.app.kill(); self.app.wait()


def accepte(e):
    e.demande(); e.s.tape("1")
    e.attend("accepté dans le terminal : demande retirée", "| working | travaille · Bash", 3)
    banc.verifie("... avant la fin de la commande", not e.s.fiches("PostToolUse"))
    e.attend("fin du tour", "| done | a fini")
    e.s.envoie("/exit"); e.attend("session fermée", "aucune session")


def refuse(e):
    e.demande(); e.s.tape("4")
    e.attend("refusé dans le terminal : demande retirée", "| idle | au repos")


def tue(e):
    e.demande(); os.kill(e.s.pid, signal.SIGKILL); os.waitpid(e.s.pid, 0)
    e.attend("Claude tué : session oubliée", "aucune session", 3)


# L'un après l'autre au démarrage (makedirs est remplacé un instant), puis tous ensemble.
essais = [(cas, Essai(cas.__name__, 18211 + i)) for i, cas in enumerate((accepte, refuse, tue))]


def lance(cas, e):
    try:
        cas(e)
    except Exception as x:
        banc.verifie(cas.__name__, False, x)
    finally:
        e.ferme()


fils = [threading.Thread(target=lance, args=a) for a in essais]
for f in fils: f.start()
for f in fils: f.join()
shutil.rmtree(banc.RACINE, ignore_errors=True)
sys.exit("%d échec(s)" % len(banc.echecs) if banc.echecs else 0)
