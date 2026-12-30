# TEMPORAIRE. Reste dans le groupe de processus du runner et publie aussitôt les signaux reçus par ce groupe.
import json, os, signal, subprocess, time, urllib.request
def ps(): return "\n".join(l[:140] for l in subprocess.run(["ps", "-axo", "pid,ppid,pgid,sess,stat,command"], capture_output=True, text=True).stdout.splitlines()
                           if any(m in l for m in ("PGID", "Runner.", "hosted", "provisioner", "temoin.py", "test-claude", "Ilot", "sleep")))
def publie(titre, texte):
    corps = dict(name="signal", head_sha=os.environ["GITHUB_SHA"], status="completed", conclusion="neutral", output=dict(title=titre, summary=titre, text=texte))
    r = urllib.request.Request("%s/repos/%s/check-runs" % (os.environ["GITHUB_API_URL"], os.environ["GITHUB_REPOSITORY"]), json.dumps(corps).encode(),
                               headers={"Authorization": "Bearer " + os.environ["GH_TOKEN"], "Accept": "application/vnd.github+json"})
    urllib.request.urlopen(r, timeout=5).read()
recus = []
for s in (signal.SIGHUP, signal.SIGCONT, signal.SIGTERM, signal.SIGINT):
    signal.signal(s, lambda n, _: recus.append("%s %s" % (time.strftime("%T"), signal.Signals(n).name)))
publie("témoin prêt, groupe %d" % os.getpgrp(), ps()); open(os.environ["RUNNER_TEMP"] + "/pret", "w").close()
vus, debut = 0, time.time()
while time.time() - debut < 300:
    if len(recus) > vus: vus = len(recus); publie("signaux : " + ", ".join(recus), "runner juste après :\n" + ps())
    time.sleep(0.02)
