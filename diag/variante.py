# TEMPORAIRE. Copie de test-claude.sh, privée d'un élément, qui note chaque commande sans ralentir.
import re, sys
t = open("test-claude.sh").read()
def remplace(a, b):
    global t
    assert t.count(a) == 1, (a, t.count(a)); t = t.replace(a, b)
v = sys.argv[1]
if v == "sans-stop": remplace("kill -STOP $APP; ", ""); remplace("kill -CONT $APP; kill -9 $APP", "kill -9 $APP")
elif v == "sans-faux":
    i, j = t.index("# --- Un faux « claude »"), t.index("# --- App lente"); t = t[:i] + t[j:]
elif v == "pause": remplace("kill -STOP $APP; ", "sleep 5; kill -STOP $APP; ")
else: assert v == "temoin"
remplace('cd "$(dirname "$0")"\n', 'cd "$(dirname "$0")"\nset -o functrace\n'
         "trap 'echo \"$ESSAI ${SECONDS}s l.$LINENO ${BASH_COMMAND:0:110}\" >> \"$J\"' DEBUG\n")
open("test-diag.sh", "w").write(t)
