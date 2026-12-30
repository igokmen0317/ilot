#!/usr/bin/python3 -I
"""Répondre depuis l'îlot, de bout en bout : vraie app (invisible), vrais clics envoyés à sa seule fenêtre,
vrai `pilote-hook`, faux Claude. Dossier personnel jetable ; le pointeur ne bouge pas.

Lancer `./build.sh` avant.
"""
import json, os, re, shutil, signal, subprocess, sys, tempfile, threading, time

ICI = os.path.dirname(os.path.realpath(__file__))
ILOT = os.path.join(ICI, "../../build/Ilot.app/Contents/MacOS/Ilot")
ACCEPTER, REFUSER, MAINTENIR, REFUSER_RISQUE, VOIR = (567, 306), (481, 306), (523, 306), (393, 306), (84, 306)
echecs = []


def verifie(nom, vrai, detail=""):
    print(("ok     " if vrai else "ÉCHEC  ") + nom + ("" if vrai else "  -> %s" % (detail,)), flush=True)
    if not vrai:
        echecs.append(nom)


class App:
    """L'îlot en mode `--essai`."""
    def __init__(self, maison):
        self.env = dict(os.environ, HOME=maison, CFFIXED_USER_HOME=maison)
        os.makedirs(maison + "/.claude", exist_ok=True)
        subprocess.run([ILOT, "--claude-installer", "--confirmer"], env=self.env, check=True, stdout=subprocess.DEVNULL)
        self.lignes = []
        self.p = subprocess.Popen([ILOT, "--essai"], env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
        threading.Thread(target=self._lire, daemon=True).start()
        self.attend("prêt")

    def _lire(self):
        for l in self.p.stdout:
            self.lignes.append(l.rstrip())

    def dit(self, texte):
        self.p.stdin.write(texte + "\n"); self.p.stdin.flush()

    def attend(self, motif, delai=8):
        fin = time.time() + delai
        while time.time() < fin:
            for l in self.lignes:
                if re.search(motif, l):
                    return l
            time.sleep(0.02)
        return None

    def etat(self):
        n = len(self.lignes); self.dit("etat")
        fin = time.time() + 5
        while time.time() < fin:
            for l in self.lignes[n:]:
                if l.startswith("etat"):
                    return l
            time.sleep(0.02)
        raise RuntimeError("l'app ne répond pas")

    def jusqua(self, motif, delai=6):
        fin = time.time() + delai
        while time.time() < fin:
            e = self.etat()
            if re.search(motif, e):
                return e
            time.sleep(0.05)
        raise RuntimeError("« %s » jamais vu : %s" % (motif, e))

    def clic(self, ou, duree=0.05):
        self.dit("clic %s %s %s" % (ou[0], ou[1], duree))

    def tue(self):
        self.p.kill(); self.p.wait()


class Hook:
    """Un hook lancé comme par Claude Code, avec la commande écrite dans settings.json."""
    def __init__(self, app, session, commande=None, source="cli", evenement="PermissionRequest", **champs):
        with open(app.env["HOME"] + "/.claude/settings.json") as f:
            cmd = json.load(f)["hooks"][evenement][0]["hooks"][0]["command"]
        recu = dict(session_id=session, cwd="/tmp/projet-" + session, hook_event_name=evenement, **champs)
        if commande is not None:
            recu.update(tool_name="Bash", tool_input={"command": commande})
        env = {k: v for k, v in app.env.items() if not k.startswith("CLAUDE") and k != "__CFBundleIdentifier"}
        env.update(CLAUDE_CODE_ENTRYPOINT=source)
        if source == "claude-vscode": env["__CFBundleIdentifier"] = "com.microsoft.VSCode"
        if source == "claude-desktop": env["CLAUDE_CODE_HOST_SESSION_ID"] = "local_abc-1"
        self.debut = time.time()
        self.p = subprocess.Popen(["/bin/sh", "-c", cmd], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.p.stdin.write(json.dumps(recu).encode()); self.p.stdin.close()

    def attend_encore(self):
        return self.p.poll() is None

    def decision(self, delai=5):
        """« allow », « deny », ou « rien » : code 0 et sortie vide."""
        self.p.wait(delai)
        self.duree = time.time() - self.debut
        sortie, erreur = self.p.stdout.read(), self.p.stderr.read()
        if self.p.returncode or erreur:
            return "code %s %s" % (self.p.returncode, erreur)
        return json.loads(sortie)["hookSpecificOutput"]["decision"]["behavior"] if sortie else "rien"


def clics(app):
    h = Hook(app, "a", "npm run build")
    app.jusqua("demande=projet-a/Terminal/À vérifier/true")
    verifie("une demande ouvre l'îlot, et le hook attend", h.attend_encore())
    app.clic(ACCEPTER); time.sleep(0.25)
    verifie("clic dans les 500 premières ms : ignoré", h.attend_encore())
    time.sleep(0.5); app.clic(ACCEPTER)
    verifie("clic sur Accepter : accord transmis", h.decision() == "allow")
    e = app.jusqua("demande=aucune")
    verifie("annoncé comme envoyé, pas comme appliqué", "accord envoyé" in e, e)
    Hook(app, "a", "npm run build", evenement="PostToolUse").decision()
    app.jusqua("sessions=réfléchit")

    h = Hook(app, "a", "npm test"); app.jusqua("demande=projet-a.*/true"); time.sleep(0.7)
    app.clic(REFUSER)
    verifie("clic sur Refuser : refus transmis", h.decision() == "deny")
    Hook(app, "a", evenement="Stop").decision()

    h = Hook(app, "a", "rm -rf dossier"); e = app.jusqua("demande=projet-a/Terminal/Risqué/true")
    verifie("risqué : pas de raccourci pour accepter", "touches=refuser " in e, e)
    time.sleep(0.7)
    app.clic(MAINTENIR); time.sleep(1.3)
    verifie("risqué : un simple clic ne suffit pas", h.attend_encore())
    app.clic(MAINTENIR, 0.7); time.sleep(1.3)
    verifie("risqué : relâché trop tôt, rien", h.attend_encore())
    app.dit("touche accepter"); time.sleep(0.3)
    verifie("risqué : raccourci sans effet", h.attend_encore())
    app.clic(MAINTENIR, 1.3)
    verifie("risqué : maintenu une seconde, accord transmis", h.decision() == "allow")
    Hook(app, "a", evenement="SessionEnd").decision()


def simultanees(app):
    un = Hook(app, "t", "npm run un"); app.jusqua("demande=projet-t/Terminal.*/true")
    deux = Hook(app, "v", "npm run deux", source="claude-vscode"); e = app.jusqua("total=2")
    verifie("la plus ancienne d'abord", "demande=projet-t/Terminal" in e, e)
    time.sleep(0.7); app.dit("touche refuser")
    verifie("terminal : sa réponse", un.decision() == "deny")
    app.jusqua("demande=projet-v/VS Code/.*/true"); app.dit("touche accepter"); time.sleep(0.25)
    verifie("la suivante n'hérite pas de l'appui précédent", deux.attend_encore())
    time.sleep(0.5); app.dit("touche accepter")
    verifie("VS Code : sa réponse", deux.decision() == "allow")
    for s in "tv": Hook(app, s, evenement="SessionEnd").decision()


def questions(app):
    """Signalées dans l'îlot, mais la réponse se donne dans Claude."""
    for outil, texte in [("AskUserQuestion", "te pose une question"), ("ExitPlanMode", "propose un plan")]:
        app.dit("ferme"); app.jusqua("ouvert=false")
        champs = dict(tool_name=outil, tool_input={"questions": []})
        Hook(app, "r", **champs).decision()
        e = app.jusqua("ouvert=true .*sessions=%s$" % texte)
        verifie("%s : l'îlot s'ouvre et la signale" % outil, True)
        verifie("... sans bouton ni raccourci", "demande=aucune touches= " in e, e)
        Hook(app, "r", evenement="PostToolUse", **champs).decision()
        verifie("... retirée une fois la réponse donnée", app.jusqua("sessions=réfléchit$") is not None)
        Hook(app, "r", evenement="SessionEnd").decision(); app.jusqua("sessions=$")


def la_bas(app):
    for session, source, lien in [("w", "claude-vscode", r'vsCode.*/tmp/projet-w.*anthropic.claude-code/open\?session=w'),
                                  ("c", "claude-desktop", "claudeApp.*claude://claude.ai/epitaxy/local_abc-1")]:
        h = Hook(app, session, "npm run la", source=source); app.jusqua("demande=projet-%s/.*/true" % session); time.sleep(0.7)
        app.clic(VOIR)
        verifie("« Voir » (%s) : aucune décision" % source, h.decision() == "rien")
        verifie("... et la bonne conversation s'ouvre", app.attend("^ouvre .*" + lien, 2), app.lignes[-3:])
        e = app.jusqua("demande=aucune")
        verifie("... toujours signalée en attente", "demande ton accord" in e, e)
        Hook(app, session, evenement="SessionEnd").decision()
    # Ouvrir une ancienne conversation dans l'app Claude lance Claude Code, sans rien lui demander.
    Hook(app, "vue", evenement="SessionStart", source="claude-desktop").decision(); time.sleep(0.3)
    verifie("conversation seulement ouverte : pas de ligne", app.etat().endswith("sessions="), app.etat())
    Hook(app, "vue", evenement="UserPromptSubmit", source="claude-desktop").decision()
    verifie("... ligne dès qu'elle travaille", app.jusqua("sessions=réfléchit") is not None)
    Hook(app, "vue", evenement="SessionEnd").decision()
    # Clic sur une ligne de session.
    Hook(app, "l", evenement="Stop", source="claude-desktop").decision(); app.jusqua("sessions=a fini")
    n = sum(l.startswith("ouvre") for l in app.lignes)
    app.dit("onglet claude"); time.sleep(0.5)
    # Première ligne, ou deuxième si le Mac demande l'accès Accessibilité au-dessus : à x = 200, celle-là n'est que du texte.
    for y in (55, 110):
        if sum(l.startswith("ouvre") for l in app.lignes) == n:
            app.clic((200, y)); time.sleep(0.4)
    verifie("clic sur une session : sa conversation", sum(l.startswith("ouvre") for l in app.lignes) == n + 1, app.lignes[-3:])
    Hook(app, "l", evenement="SessionEnd").decision()
    h = Hook(app, "q", evenement="PermissionRequest", tool_name="AskUserQuestion", tool_input={"questions": []})
    verifie("question : laissée à Claude, sans attendre", h.decision() == "rien" and h.duree < 0.4, h.duree)
    Hook(app, "q", evenement="SessionEnd").decision()
    questions(app)
    # Répondu dans Claude : le hook est arrêté par SIGTERM.
    h = Hook(app, "s", "npm run ici"); app.jusqua("demande=projet-s/.*/true"); h.p.terminate()
    verifie("hook arrêté par Claude : muet", h.decision() == "rien")
    app.jusqua("demande=projet-s/.*/false")
    verifie("... et plus de bouton", "touches= " in app.etat(), app.etat())
    Hook(app, "s", evenement="SessionEnd").decision()


def journal(app):
    def lignes():
        n = len(app.lignes); app.dit("journal"); fin = time.time() + 5
        while time.time() < fin:
            for l in app.lignes[n:]:
                if l.startswith("journal"): return l[8:].split(" ; ") if l[8:] else []
            time.sleep(0.02)
        raise RuntimeError("pas de journal")

    def jusqua(attendu):
        fin = time.time() + 4
        while time.time() < fin and lignes() != attendu: time.sleep(0.05)
        return lignes() == attendu

    c = "API_TOKEN=hunter22 npm run un"
    h = Hook(app, "j", c, source="claude-desktop"); app.jusqua("demande=projet-j/.*/true")
    verifie("journal : une demande en attente n'y est pas", lignes() == [], lignes())
    time.sleep(0.7); app.dit("touche accepter"); h.decision()
    un = "projet-j/App Claude/%s/À vérifier/API_TOKEN=••• npm run un"
    verifie("journal : accord envoyé, secret masqué", jusqua([un % "Accord envoyé"]), lignes())
    Hook(app, "j", c, source="claude-desktop", evenement="PostToolUse").decision()
    verifie("journal : accepté, une fois l'exécution vue", jusqua([un % "Accepté"]), lignes())
    h = Hook(app, "j", "rm -rf deux", source="claude-desktop"); app.jusqua("demande=projet-j/.*/true"); time.sleep(0.7)
    app.dit("touche refuser"); h.decision()
    deux = "projet-j/App Claude/Refus envoyé/Risqué/rm -rf deux"
    verifie("journal : refus, le plus récent d'abord", jusqua([deux, un % "Accepté"]), lignes())
    h = Hook(app, "j", "npm run trois", source="claude-desktop"); app.jusqua("demande=projet-j/.*/true")
    h.p.terminate(); Hook(app, "j", evenement="Stop", source="claude-desktop").decision()
    trois = "projet-j/App Claude/Répondu ailleurs/À vérifier/npm run trois"
    verifie("journal : répondu ailleurs", jusqua([trois, deux, un % "Accepté"]), lignes())
    # Session fermée : la ligne du journal mène quand même à sa conversation.
    Hook(app, "j", evenement="SessionEnd", source="claude-desktop").decision(); app.jusqua("sessions=$")
    app.dit("onglet claude"); time.sleep(0.5)
    if len(sys.argv) > 1: app.dit("photo %s/liste.png" % sys.argv[1]); time.sleep(0.3)
    # Pas de clic sur « Voir » : au-dessus, une ligne peut ouvrir Réglages Système selon le Mac.
    app.dit("voir-journal"); time.sleep(0.8)
    if len(sys.argv) > 1: app.dit("photo %s/journal.png" % sys.argv[1]); time.sleep(0.3)
    app.clic((200, 95))
    verifie("journal : un clic rouvre la conversation", app.attend("^ouvre .*epitaxy/local_abc-1", 2), app.lignes[-3:])
    app.clic((600, 48))
    verifie("journal : effacé", jusqua([]), lignes())


def pannes(app):
    h = Hook(app, "k", "npm run tue"); app.jusqua("demande=projet-k/.*/true"); app.tue()
    verifie("app tuée pendant une demande : Claude reprend la main", h.decision(1) == "rien")
    h = Hook(app, "k", "npm run ferme")
    verifie("app fermée : %d ms" % (h.decision() == "rien" and h.duree * 1000), h.duree < 0.3)


def figee(app):
    os.kill(app.p.pid, signal.SIGSTOP)
    h = Hook(app, "f", "npm run fige"); d = h.decision()
    # 500 ms sur GitHub seulement : un à-coup de leurs machines ne doit pas faire échouer la CI.
    limite = 0.5 if os.environ.get("GITHUB_ACTIONS") == "true" else 0.3
    verifie("app figée : muet en %d ms" % (h.duree * 1000), d == "rien" and h.duree < limite)
    os.kill(app.p.pid, signal.SIGCONT)
    e = app.jusqua("projet-f/.*/false")
    verifie("... au réveil, elle ne propose plus de répondre", "touches= " in e, e)
    app.tue()


def lance(nom, *cas):
    app = App(RACINE + "/" + nom)
    for c in cas:
        try:
            c(app)
        except Exception as x:
            verifie(c.__name__, False, repr(x))
    if app.p.poll() is None:
        app.tue()


if __name__ == "__main__":
    # Chemin court : une prise locale est limitée à 103 caractères.
    RACINE = tempfile.mkdtemp(prefix="d-", dir="/tmp")
    # Mesure un délai : seule, sans les autres apps d'essai.
    lance("5", figee)
    fils = [threading.Thread(target=lance, args=a) for a in
            [("1", clics), ("2", simultanees), ("3", la_bas), ("4", pannes), ("6", journal)]]
    for f in fils: f.start()
    for f in fils: f.join()
    shutil.rmtree(RACINE, ignore_errors=True)
    sys.exit("%d échec(s)" % len(echecs) if echecs else 0)
