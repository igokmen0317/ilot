# TEMPORAIRE. Lance un geste dans une session à part ; le chef du groupe note les signaux que tout le groupe reçoit.
import os, signal, subprocess, sys, time
def isole(nom, geste):
    sys.stdout.flush()
    if (pid := os.fork()) == 0:
        os.setsid(); recus, debut = [], time.time()
        for s in (signal.SIGHUP, signal.SIGCONT, signal.SIGTERM):
            signal.signal(s, lambda n, _: recus.append("%s à %.1f s" % (signal.Signals(n).name, time.time() - debut)))
        r = geste(); print("%s : %s ; signaux reçus par le groupe : %s" % (nom, r, recus or "aucun"), flush=True); os._exit(0)
    os.waitpid(pid, 0)
def mini(fige):
    def f():
        a = subprocess.Popen(["sleep", "20"])
        subprocess.run(["/bin/sh", "-c", "sleep 1 & exit"])
        if fige: os.kill(a.pid, signal.SIGSTOP)
        fin = time.time() + 2.5
        while time.time() < fin: time.sleep(0.1)
        etat = a.poll(); a.kill(); return "autre programme du groupe %s" % ("vivant" if etat is None else "tué par le signal %d" % -etat)
    return f
def script():
    p = subprocess.Popen(["bash", "./test-claude.sh"], stdout=open("sortie.txt", "w"), stderr=subprocess.STDOUT)
    while p.poll() is None: time.sleep(0.1)
    return "code %d, dernière ligne « %s »" % (p.returncode, open("sortie.txt").read().strip().splitlines()[-1])
print(subprocess.run(["ps", "-axo", "pid,ppid,pgid,stat,command"], capture_output=True, text=True).stdout.splitlines()[0])
for l in subprocess.run(["ps", "-axo", "pid,ppid,pgid,stat,command"], capture_output=True, text=True).stdout.splitlines():
    if "Runner." in l or "groupe.py" in l: print(l[:150])
for i in range(3): isole("minimal, rien de figé", mini(False)); isole("minimal, un programme figé", mini(True))
for i in range(3): isole("test-claude.sh", script)
