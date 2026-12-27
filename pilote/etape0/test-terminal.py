#!/usr/bin/python3 -I
"""Rejoue l'étape 0 dans un pseudo-terminal : vrai Claude Code, faux modèle, dossier personnel jetable.

Aucun compte, aucun réseau. Vérifie les comportements sur lesquels Pilote s'appuie (voir NOTES.md).
Usage : test-terminal.py [dossier où copier les captures anonymisées]
"""
import fcntl, glob, json, os, pty, re, select, shutil, signal, struct, subprocess, sys, tempfile, termios, threading, time

ICI = os.path.dirname(os.path.realpath(__file__))
CLE = "sk-ant-test-000000000000"
echecs = []


def verifie(nom, vrai, detail=""):
    print(("ok     " if vrai else "ÉCHEC  ") + nom + ("" if vrai else "  -> %s" % detail), flush=True)
    if not vrai:
        echecs.append(nom)


class Session:
    def __init__(self, nom, port, silence, reponse):
        self.nom, self.base = nom, os.path.join(RACINE, nom)
        self.projet, maison = os.path.join(self.base, "projet"), os.path.join(self.base, "maison")
        os.makedirs(maison)
        subprocess.run([sys.executable, os.path.join(ICI, "etape0.py"), "preparer", self.projet],
                       check=True, stdout=subprocess.DEVNULL)
        with open(os.path.join(maison, ".claude.json"), "w") as f:
            json.dump({"hasCompletedOnboarding": True, "theme": "dark",
                       "customApiKeyResponses": {"approved": [CLE[-20:]], "rejected": []},
                       "projects": {self.projet: {"hasTrustDialogAccepted": True,
                                                  "hasCompletedProjectOnboarding": True}}}, f)
        self.modele = subprocess.Popen([sys.executable, os.path.join(ICI, "faux-modele.py"), str(port)])
        env = {"HOME": maison, "PATH": os.environ["PATH"], "TERM": "xterm-256color", "LANG": "en_US.UTF-8",
               "ANTHROPIC_API_KEY": CLE, "ANTHROPIC_BASE_URL": "http://127.0.0.1:%d" % port, "IS_SANDBOX": "1",
               "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1", "DISABLE_AUTOUPDATER": "1",
               "PILOTE_DELAI_SILENCE": str(silence), "PILOTE_DELAI_REPONSE": str(reponse)}
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(self.projet)
            os.execvpe("claude", ["claude", "--permission-mode", "default"], env)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 130, 0, 0))
        self.ecran = ""
        threading.Thread(target=self._lire, daemon=True).start()

    def _lire(self):
        while True:
            try:
                self.ecran += os.read(self.fd, 65536).decode("utf-8", "replace")
            except OSError:
                return

    def tape(self, texte):
        os.write(self.fd, texte.encode())

    def envoie(self, texte):
        self.tape(texte)
        time.sleep(0.7)
        self.tape("\r")

    def fiches(self, evenement=None, contient=""):
        r = []
        for c in sorted(glob.glob(os.path.join(self.projet, "enregistrements", "*.json"))):
            with open(c) as f:
                fiche = json.load(f)
            if evenement in (None, fiche["evenement"]) and contient in json.dumps(fiche["recu"]):
                r.append(fiche)
        return r

    def attend(self, evenement, contient="", delai=25):
        fin = time.time() + delai
        while time.time() < fin:
            f = self.fiches(evenement, contient)
            if f:
                return f[-1]
            time.sleep(0.1)
        propre = re.sub(r"\x1b\[[0-9;?>]*[A-Za-z]", " ", self.ecran)[-1500:]
        raise RuntimeError("%s : %s %s jamais reçu. Écran :\n%s" % (self.nom, evenement, contient, propre))

    def demande(self, contient):
        """Attend la demande, puis laisse passer la protection de Claude contre la frappe accidentelle."""
        f = self.attend("PermissionRequest", contient)
        time.sleep(1.5)
        return f

    def ferme(self):
        self.modele.terminate()
        try:
            os.kill(self.pid, signal.SIGKILL)
            os.waitpid(self.pid, 0)
        except OSError:
            pass


def parcours(s):
    s.attend("SessionStart"); time.sleep(2)
    s.envoie("SCENARIO DOSSIER=%s " % s.projet)
    s.demande("a-repondre")
    verifie("source : CLAUDE_CODE_ENTRYPOINT=cli",
            s.fiches("SessionStart")[0]["environnement"].get("CLAUDE_CODE_ENTRYPOINT") == "cli")
    s.tape("1")
    apres = s.attend("PostToolUse", "a-repondre")
    verifie("la demande s'affiche pendant que le hook attend", apres["debut"] - s.fiches("PermissionRequest")[0]["debut"] < 8)
    s.attend("PostToolUse", "b-accepter")
    verifie("accepter depuis le hook", os.path.exists(os.path.join(s.projet, "b-accepter.txt")))
    f = s.attend("PermissionRequest", "d-note")
    verifie("refuser depuis le hook", not os.path.exists(os.path.join(s.projet, "c-refuser.txt")))
    while time.time() < f["debut"] + 9.5:
        time.sleep(0.2)
    verifie("silence du hook : pas de décision", "aucune décision" in s.fiches("PermissionRequest", "d-note")[0]["issue"])
    s.tape("1")
    s.attend("PostToolUse", "d-note")
    verifie("silence du hook : la demande restait valable là-bas", os.path.exists(os.path.join(s.projet, "d-note.txt")))
    q = s.demande("Quelle couleur")
    verifie("une question passe aussi par PermissionRequest", q["recu"]["tool_name"] == "AskUserQuestion")
    s.tape("\r")
    s.attend("PostToolUseFailure"); s.attend("Stop"); time.sleep(1)
    s.envoie("PANNE")
    s.attend("StopFailure"); time.sleep(1)
    s.envoie("/exit")
    s.attend("SessionEnd")


def accepte_la_bas(s):
    s.attend("SessionStart"); time.sleep(2)
    s.envoie("LONGUE DOSSIER=%s " % s.projet)
    s.demande("longue"); s.tape("1"); time.sleep(4)
    verifie("accepté là-bas : aucun signal tant que la commande tourne",
            s.fiches("PermissionRequest")[0]["issue"] == "en attente" and not s.fiches("PostToolUse"),
            s.fiches("PermissionRequest")[0]["issue"])
    s.attend("PostToolUse", "longue")
    verifie("accepté là-bas : PostToolUse à la fin", s.fiches("PermissionRequest")[0]["issue"] == "en attente")


def refuse_la_bas(s):
    s.attend("SessionStart"); time.sleep(2)
    s.envoie("LONGUE DOSSIER=%s " % s.projet)
    s.demande("longue"); s.tape("4")
    i = s.attend("Interrupt")
    time.sleep(0.5)
    verifie("refusé là-bas : Interrupt permission_denied", i["recu"].get("reason") == "permission_denied")
    verifie("refusé là-bas : le hook reçoit SIGTERM", "SIGTERM" in s.fiches("PermissionRequest")[0]["issue"],
            s.fiches("PermissionRequest")[0]["issue"])


def trop_tard(s):
    s.attend("SessionStart"); time.sleep(2)
    s.envoie("TARDIVE DOSSIER=%s " % s.projet)
    s.demande("b-accepter"); s.tape("1")
    s.attend("Stop")
    verifie("réponse du hook après celle du terminal : sans effet", len(s.fiches("PostToolUse")) == 1
            and s.fiches("PermissionRequest")[0]["issue"].startswith("réponse envoyée"),
            s.fiches("PermissionRequest")[0]["issue"])


def claude_tue(s):
    s.attend("SessionStart"); time.sleep(2)
    s.envoie("LONGUE DOSSIER=%s " % s.projet)
    s.demande("longue")
    os.kill(s.pid, signal.SIGKILL)
    time.sleep(1.5)
    f = s.fiches("PermissionRequest")[0]["issue"]
    verifie("Claude tué : le hook s'en aperçoit", "fermée" in f or "orphelin" in f, f)
    verifie("Claude tué : pas de SessionEnd", not s.fiches("SessionEnd"))


RACINE = os.path.realpath(tempfile.mkdtemp(prefix="pilote-"))

def lance(cas, port, silence, reponse):
    s = Session(cas.__name__, port, silence, reponse)
    try:
        cas(s)
    except Exception as e:
        verifie(cas.__name__, False, e)
    finally:
        s.ferme()


if __name__ == "__main__":
    version = subprocess.run(["claude", "--version"], capture_output=True, text=True).stdout.strip()
    print("%s sur %s" % (version, os.uname().sysname))
    fils = [threading.Thread(target=lance, args=a) for a in
            [(parcours, 18201, 9, 3), (accepte_la_bas, 18202, 25, 3), (refuse_la_bas, 18203, 25, 3),
             (trop_tard, 18204, 25, 6), (claude_tue, 18205, 25, 3)]]
    for f in fils:
        f.start()
    for f in fils:
        f.join()
    if len(sys.argv) > 1 and not echecs:
        for nom in ("parcours", "refuse_la_bas"):
            subprocess.run([sys.executable, os.path.join(ICI, "etape0.py"), "exporter",
                            os.path.join(RACINE, nom, "projet"), os.path.join(os.path.abspath(sys.argv[1]), nom)],
                           check=True, env=dict(os.environ, HOME=os.path.join(RACINE, nom, "maison")))
    shutil.rmtree(RACINE, ignore_errors=True)
    sys.exit("%d échec(s)" % len(echecs) if echecs else 0)
