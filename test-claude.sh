#!/bin/bash
# Teste le suivi de Claude Code de bout en bout, sans interface, dans un dossier personnel jetable :
# installation, vrai pilote-hook, vrai récepteur d'Îlot, délais, app fermée, figée ou tuée, désinstallation.
set -euo pipefail
# Le script se relance une fois dans sa propre session de processus : il fige Îlot, et macOS envoie alors
# SIGHUP à tout le groupe de l'appelant, où la CI de GitHub a ses programmes. Ctrl-C et SIGTERM sont retransmis.
if [[ -z "${TEST_CLAUDE_ISOLE:-}" ]]; then
    TEST_CLAUDE_ISOLE=1 exec /usr/bin/python3 -c '
import os,signal,subprocess,sys
p=subprocess.Popen(["/bin/bash"]+sys.argv[1:],start_new_session=True)
for s in (signal.SIGHUP,signal.SIGINT,signal.SIGTERM): signal.signal(s,lambda *_: os.killpg(p.pid,signal.SIGTERM))
r=p.wait(); sys.exit(r if r>=0 else 128-r)' "$0" "$@"
fi
cd "$(dirname "$0")"
BIN="$PWD/build/Ilot.app/Contents/MacOS/Ilot"
# Chemin court : une prise locale est limitée à 103 caractères.
export HOME="$(mktemp -d /tmp/pilote.XXXXXX)"
CONF="$HOME/.claude/settings.json"; JOURNAL="$HOME/journal"
mkdir -p "$HOME/.claude"
APP=; FAUX=; fin() { kill -CONT $APP 2>/dev/null || true; kill $APP $FAUX 2>/dev/null || true; }; trap fin EXIT

verifie() { [[ "$2" == "$3" ]] || { echo "ÉCHEC $1 : « $2 » au lieu de « $3 »"; exit 1; }; echo "ok  $1"; }
attend() { local i v; for i in {1..40}; do v=$(tail -1 "$JOURNAL"); [[ "$v" == "$2" ]] && { echo "ok  $1"; return; }; sleep 0.05; done; echo "ÉCHEC $1 : « $v » au lieu de « $2 »"; exit 1; }

# --- Installation
printf '{\n  "model": "opus",\n  "hooks": {\n    "Stop": [\n      {\n        "hooks": [\n          {\n            "type": "command",\n            "command": "echo a/b"\n          }\n        ]\n      }\n    ]\n  }\n}\n' > "$CONF"
cp "$CONF" "$HOME/original"
"$BIN" --claude-installer > "$HOME/apercu"
verifie "aperçu : rien n'est écrit" "$(cmp "$CONF" "$HOME/original" && echo identique)" identique
verifie "aperçu : chaque hook est montré" "$(grep -c '^+.*/pilote-hook' "$HOME/apercu")" 12
"$BIN" --claude-installer --confirmer > /dev/null; "$BIN" --claude-installer --confirmer > /dev/null
verifie "installation sans doublon" "$(jq '[.hooks[][].hooks[]|select(.command|contains("pilote-hook"))]|length' "$CONF")" 12
verifie "hook existant conservé" "$(jq -r '.hooks.Stop[0].hooks[0].command' "$CONF")" "echo a/b"
verifie "copie datée" "$(cmp "$CONF".avant-pilote-* "$HOME/original" && echo identique)" identique

# On exécute la commande réellement écrite dans settings.json, lancée par un faux « claude ».
CMD=$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$CONF")
json() { printf '{"session_id":"%s","cwd":"/x/projet","prompt":"SECRET","hook_event_name":"%s"%s}' "$1" "$2" "${3:-}"; }
envoie() { # session, événement, champs, source
    local sortie code=0
    sortie=$(json "$1" "$2" "${3:-}" | CLAUDE_CODE_ENTRYPOINT="${4:-cli}" /bin/sh -c "$CMD" 2>&1) || code=$?
    [[ -z "$sortie" && $code == 0 ]] || { echo "ÉCHEC $2 : code $code, sortie « $sortie »"; exit 1; }
}
# Limite quand Îlot est figé. 500 ms sur GitHub seulement : un à-coup de leurs machines ne doit pas faire échouer la CI.
FIGEE=300; [[ "${GITHUB_ACTIONS:-}" != true ]] || FIGEE=500
# Pire de 20 essais, en millisecondes.
delai() { json s1 PermissionRequest ',"tool_name":"Bash","tool_input":{"command":"ls"}' > "$HOME/e.json"
    CMD="$CMD" E="$HOME/e.json" /usr/bin/python3 -c '
import os,subprocess,time
t=[]
for _ in range(20):
    a=time.time(); r=subprocess.run(["/bin/sh","-c",os.environ["CMD"]],stdin=open(os.environ["E"]),capture_output=True); t.append((time.time()-a)*1000)
    assert r.returncode==0 and not r.stdout and not r.stderr, r
t.sort(); print(round(t[10]),round(t[-1]))'; }
rapide() { local m p; read -r m p <<< "$(delai)"; [[ -n "$p" && $p -lt ${2:-300} ]] || { echo "ÉCHEC $1 : $p ms"; exit 1; }; echo "ok  $1 : $m ms en général, $p ms au pire"; }

rapide "app fermée, rien écrit"

# --- Suivi des sessions
"$BIN" --pilote-seul > "$JOURNAL" & APP=$!
attend "démarrage" "aucune session"
envoie s1 SessionStart ',"source":"startup"'; attend "terminal : ouverture" "s1 | projet | Terminal | idle | au repos"
envoie s1 UserPromptSubmit; attend "au travail" "s1 | projet | Terminal | working | réfléchit"
envoie s1 PreToolUse ',"tool_name":"Bash"'; attend "outil en cours" "s1 | projet | Terminal | working | travaille · Bash"
envoie s1 PermissionRequest ',"tool_name":"Bash","tool_input":{"command":"SECRET"}'; attend "demande" "s1 | projet | Terminal | waiting | demande ton accord · Bash"
envoie s2 PermissionRequest ',"tool_name":"AskUserQuestion"' claude-vscode
attend "VS Code en même temps" "s1 | projet | Terminal | waiting | demande ton accord · Bash ; s2 | projet | VS Code | waiting | te pose une question"
envoie s1 PostToolUse ',"tool_name":"Bash","tool_input":{"command":"SECRET"}'
attend "chaque session garde sa demande" "s1 | projet | Terminal | working | réfléchit ; s2 | projet | VS Code | waiting | te pose une question"
envoie s2 SessionEnd; envoie s1 StopFailure; attend "erreur" "s1 | projet | Terminal | failed | arrêté par une erreur"
envoie s1 Stop; attend "fin" "s1 | projet | Terminal | done | a fini"
envoie s3 UserPromptSubmit "" claude-desktop; attend "app Claude" "s1 | projet | Terminal | done | a fini ; s3 | projet | App Claude | working | réfléchit"
envoie s3 SessionEnd; envoie s1 SessionEnd; attend "fermeture" "aucune session"
envoie s4 Stop "" autre; attend "source inconnue" "s4 | projet | Claude Code | done | a fini"; envoie s4 SessionEnd
echo 'pas du json' | /bin/sh -c "$CMD"; verifie "JSON illisible : ignoré" "$?" 0
verifie "aucun contenu sur le disque" "$(grep -rls SECRET "$HOME/Library" "$JOURNAL" | wc -l | tr -d ' ')" 0
verifie "dossier réservé" "$(stat -f %Lp "$HOME/Library/Application Support/Ilot/pilote")" 700

# --- Un faux « claude » : accord donné ailleurs, puis arrêt brutal
cat > "$HOME/faux.py" <<'P'
import json,os,subprocess,sys,time
def hook(nom,**k): subprocess.run(["/bin/sh","-c",os.environ["CMD"]],input=json.dumps(dict(session_id="s5",cwd="/x/projet",hook_event_name=nom,**k)).encode(),env=dict(os.environ,CLAUDE_CODE_ENTRYPOINT="cli"))
c="sleep 3; echo 'fini' > /dev/null"
hook("PermissionRequest",tool_name="Bash",tool_input={"command":c})
sys.stdin.readline()
subprocess.Popen(["/bin/zsh","-c","true && eval '"+c.replace("'","'\"'\"'")+"' < /dev/null && pwd -P >| /dev/null"]); time.sleep(60)
P
mkfifo "$HOME/go"
CMD="$CMD" /usr/bin/python3 "$HOME/faux.py" < "$HOME/go" & FAUX=$!
exec 7> "$HOME/go"
attend "demande du faux claude" "s5 | projet | Terminal | waiting | demande ton accord · Bash"
echo >&7; attend "accord donné ailleurs : vu avant la fin de la commande" "s5 | projet | Terminal | working | travaille · Bash"
kill -9 $FAUX; attend "claude tué : session oubliée" "aucune session"; exec 7>&-

# --- App lente, figée, tuée
rapide "app ouverte"
kill -STOP $APP; rapide "app figée" $FIGEE
json s1 PostToolUse ',"tool_name":"Write","tool_input":{"content":"'"$(head -c 400000 /dev/zero | tr '\0' a)"'"}' > "$HOME/gros.json"
SECONDES=$( { TIMEFORMAT=%R; time /bin/sh -c "$CMD" < "$HOME/gros.json"; } 2>&1 ); verifie "app figée, gros message : abandonné à temps ($SECONDES s)" "$(echo "$SECONDES * 1000 < $FIGEE" | bc)" 1
kill -CONT $APP; kill -9 $APP; wait $APP 2>/dev/null || true
rapide "app tuée"
"$BIN" --pilote-seul > "$JOURNAL" & APP=$!
attend "relance après un arrêt brutal" "aucune session"
envoie s6 Stop; attend "suivi repris" "s6 | projet | Terminal | done | a fini"
DEBUT=$(ps -o time= -p $APP); sleep 5; verifie "au repos : aucun temps processeur" "$(ps -o time= -p $APP)" "$DEBUT"
verifie "aucune connexion réseau" "$(lsof -nP -a -i -p $APP | wc -l | tr -d ' ')" 0
kill $APP; wait $APP 2>/dev/null || true

# --- Désinstallation
echo '{}' | "$BIN" --claude-hook; verifie "ancien hook : muet" "$?" 0
"$BIN" --claude-retirer --confirmer > /dev/null
verifie "désinstallation : réglages d'origine, à l'octet près" "$(cmp "$CONF" "$HOME/original" && echo identique)" identique
echo '{ cassé' > "$CONF"
if "$BIN" --claude-installer --confirmer 2>/dev/null; then echo "ÉCHEC : JSON invalide accepté"; exit 1; fi
verifie "JSON invalide laissé intact" "$(cat "$CONF")" "{ cassé"
