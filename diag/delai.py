# TEMPORAIRE. Îlot figé : durée du hook comparée à une simple pause de 200 ms, en alternance, sur la même machine.
import json, os, signal, subprocess, tempfile, time
B = os.path.abspath("build/Ilot.app/Contents/MacOS/Ilot")
os.environ["HOME"] = H = tempfile.mkdtemp(prefix="pilote.", dir="/tmp"); os.mkdir(H + "/.claude"); C = H + "/.claude/settings.json"
open(C, "w").write("{}"); subprocess.run([B, "--claude-installer", "--confirmer"], check=True, stdout=subprocess.DEVNULL)
hook = json.load(open(C))["hooks"]["PreToolUse"][0]["hooks"][0]["command"]
demande = json.dumps(dict(session_id="s1", cwd="/x", hook_event_name="PermissionRequest", tool_name="Bash", tool_input=dict(command="ls"))).encode()
def duree(c):
    a = time.time(); r = subprocess.run(["/bin/sh", "-c", c], input=demande, capture_output=True); d = (time.time() - a) * 1000
    assert r.returncode == 0 and not r.stdout, r
    return d
app = subprocess.Popen([B, "--pilote-seul"], stdout=subprocess.DEVNULL, start_new_session=True); time.sleep(2)
os.kill(app.pid, signal.SIGSTOP); mesures = dict(hook=[], pause=[]); fin = time.time() + 75
try:
    while time.time() < fin:
        mesures["hook"].append(duree(hook)); mesures["pause"].append(duree("sleep 0.2"))
finally: app.kill()
for n, t in mesures.items():
    t.sort(); print("%s : %d essais, médiane %d, 95 %% sous %d, pire %d ms, au-dessus de 300 ms : %d" % (n, len(t), t[len(t)//2], t[len(t)*95//100], t[-1], sum(x > 300 for x in t)))
print("charge :", os.getloadavg(), "cœurs :", os.cpu_count())
