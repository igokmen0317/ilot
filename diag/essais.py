# TEMPORAIRE. Fige un programme avec SIGSTOP juste après une rafale de processus, dans plusieurs variantes.
import json, os, signal, subprocess, sys, tempfile, time
quoi, journal = sys.argv[1], open(sys.argv[2], "a", buffering=1)
def dit(*a): print(time.strftime("%T"), *a, file=journal)
RAFALE = "import os,subprocess,sys\nfor _ in range(20): subprocess.run(['/bin/sh','-c',sys.argv[1]],stdin=open(sys.argv[2]) if sys.argv[2] else subprocess.DEVNULL,capture_output=True)"

def app(variante):
    maison = tempfile.mkdtemp(prefix="g-", dir="/tmp"); bins = os.path.abspath("build/Ilot.app/Contents/MacOS")
    evt = maison + "/e.json"
    with open(evt, "w") as f:
        json.dump(dict(session_id="s1", cwd="/x/projet", hook_event_name="PermissionRequest", tool_name="Bash", tool_input=dict(command="ls")), f)
    env = dict(os.environ, HOME=maison, CLAUDE_CODE_ENTRYPOINT="cli")
    p = subprocess.Popen([bins + "/Ilot", "--pilote-seul"], env=env, stdout=subprocess.DEVNULL); time.sleep(0.6)
    def rafale(): subprocess.run(["/usr/bin/python3", "-c", RAFALE, "exec '%s/pilote-hook'" % bins, evt], env=env)
    if variante != "neuve": rafale()
    if variante == "repos": time.sleep(1.5)
    os.kill(p.pid, signal.SIGSTOP); dit("   figé"); rafale(); dit("   rafale finie")
    os.kill(p.pid, signal.SIGCONT); p.kill(); p.wait()

def mini(variante):
    """Le même geste avec un programme minimal, sans Îlot."""
    p = subprocess.Popen([os.environ["MINI"], variante], stdin=subprocess.PIPE, text=True, bufsize=1); time.sleep(0.4)
    def rafale():
        r = subprocess.Popen(["/usr/bin/python3", "-c", "import time;time.sleep(0.15)\n" + RAFALE, "sleep 0.01", ""])
        p.stdin.write("%d\n" % r.pid); r.wait()
    rafale(); os.kill(p.pid, signal.SIGSTOP); dit("   figé")
    subprocess.run(["/usr/bin/python3", "-c", RAFALE, "sleep 0.1", ""]); dit("   rafale finie")
    os.kill(p.pid, signal.SIGCONT); p.kill(); p.wait()

variantes, geste, fois = (("neuve", "repos", "aussitot"), app, 6) if quoi == "app" else (("temoin", "exit", "fork"), mini, 10)
for v in variantes:
    for i in range(fois): dit(v, i + 1); geste(v)
dit("TOUT EST PASSÉ")
time.sleep(3)
