# TEMPORAIRE. test-claude.sh, avec un seul élément changé, qui note chaque commande sans ralentir.
import sys
def remplace(t, a, b):
    assert t.count(a) == 1, (a, t.count(a)); return t.replace(a, b)
t, v = open("test-claude.sh").read(), sys.argv[1]
M = "Sources/Ilot/PilotMonitor.swift"; app = open(M).read()
if v == "enfant-long": t = remplace(t, 'c="sleep 3; echo', 'c="sleep 40; echo')
elif v == "enfant-tue": t = remplace(t, "kill -STOP $APP; ", "pkill -9 -f 'sleep 3' || true; sleep 0.1; kill -STOP $APP; ")
elif v == "sans-fork":
    app = remplace(app, "guard let since = state.requests.first(where: { $0.id == request })?.since else { return }", "guard false, let since = state.requests.first(where: { $0.id == request })?.since else { return }")
    t = remplace(t, 'attend "accord donné ailleurs : vu avant la fin de la commande" "s5 | projet | Terminal | working | travaille · Bash"', "sleep 0.15")
elif v == "sans-exit":
    app = remplace(app, "guard exits[pid] == nil else { return }", "guard false, exits[pid] == nil else { return }")
    t = remplace(t, 'attend "claude tué : session oubliée" "aucune session"', "sleep 0.15")
    t = remplace(t, 'attend "suivi repris" "s6 | projet | Terminal | done | a fini"', "sleep 0.3")
else: assert v == "temoin"
t = remplace(t, 'cd "$(dirname "$0")"\n', 'cd "$(dirname "$0")"\nset -o functrace\n'
         "trap 'echo \"$ESSAI ${SECONDS}s l.$LINENO ${BASH_COMMAND:0:110}\" >> \"$J\"' DEBUG\n")
open("test-diag.sh", "w").write(t); open(M, "w").write(app)
