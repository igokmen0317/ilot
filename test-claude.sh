#!/bin/bash
# Teste l'installation des hooks et le suivi des sessions dans un dossier personnel jetable.
set -euo pipefail
cd "$(dirname "$0")"
BIN="$PWD/build/Ilot.app/Contents/MacOS/Ilot"
export HOME="$(mktemp -d)"
CONF="$HOME/.claude/settings.json"
ETAT="$HOME/Library/Application Support/Ilot/claude/s1.json"
mkdir -p "$HOME/.claude"

verifie() { [[ "$2" == "$3" ]] || { echo "ÉCHEC $1 : « $2 » au lieu de « $3 »"; exit 1; }; echo "ok  $1"; }

echo '{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo a/b"}]}]}}' > "$CONF"
AVANT=$(jq -S . "$CONF")
"$BIN" --claude-installer
"$BIN" --claude-installer
verifie "installation sans doublon" "$(jq '[.hooks[][].hooks[]|select(.command|contains("--claude-hook"))]|length' "$CONF")" 8
verifie "hook existant conservé" "$(jq -r '.hooks.Stop[0].hooks[0].command' "$CONF")" "echo a/b"
verifie "sauvegarde" "$(jq -S . "$CONF.avant-ilot")" "$AVANT"

# On exécute la commande réellement écrite dans settings.json.
CMD=$(jq -r '.hooks.PreToolUse[0].hooks[0].command' "$CONF")
envoie() {
    local json sortie
    json=$(printf '{"session_id":"s1","cwd":"/x/projet","prompt":"SECRET","tool_input":{"command":"SECRET"},"hook_event_name":"%s"%s}' "$1" "${2:-}")
    jq -e . <<< "$json" > /dev/null || { echo "ÉCHEC : JSON de test invalide : $json"; exit 1; }
    sortie=$(sh -c "$CMD" <<< "$json" 2>&1)
    verifie "  sortie vide ($1)" "$sortie" ""
}
etat() { verifie "$1" "$(jq -r .status "$ETAT")" "$2"; }

envoie SessionStart ',"source":"startup"'; etat "ouverture" idle
envoie UserPromptSubmit; etat "prompt" working
envoie PreToolUse ',"tool_name":"Bash"'; verifie "outil" "$(jq -r .tool "$ETAT")" Bash
envoie PermissionRequest ',"tool_name":"Bash"'; etat "autorisation" waiting
envoie PostToolUse ',"tool_name":"Bash"'; etat "reprise" working
envoie PreToolUse ',"tool_name":"AskUserQuestion"'; etat "question" waiting
envoie Stop; etat "fin" done
envoie Notification ',"notification_type":"idle_prompt"'; etat "rappel d'inactivité ignoré" done
envoie PreToolUse ',"tool_name":"Read","agent_id":"a1"'; etat "sous-agent ignoré" done
verifie "projet" "$(jq -r .project "$ETAT")" projet
verifie "processus vivant" "$(kill -0 "$(jq -r .pid "$ETAT")" && echo oui)" oui
verifie "aucun contenu enregistré" "$(grep -c SECRET "$ETAT" || true)" 0

# Répondre depuis l'îlot. Un processus quelconque joue le rôle de l'app.
DOSSIER="$HOME/Library/Application Support/Ilot/claude"
echo -n $$ > "$DOSSIER/app.pid"
demande() { # commande, réponse
    printf '{"session_id":"s1","cwd":"/x/projet","tool_name":"%s","tool_input":{"command":"ls -la"},"hook_event_name":"PermissionRequest"}' "$1" \
        | sh -c "$(jq -r '.hooks.PermissionRequest[0].hooks[0].command' "$CONF")" > "$HOME/sortie" &
    HOOK=$!
    for _ in {1..20}; do D=$(ls "$DOSSIER/demandes" 2>/dev/null | grep json || true); [[ -n "$D" ]] && break; sleep 0.1; done
}
verifie "délai pour répondre" "$(jq '.hooks.PermissionRequest[0].hooks[0].timeout' "$CONF")" 600
demande Bash
verifie "commande montrée en entier" "$(jq -r .detail "$DOSSIER/demandes/$D")" "ls -la"
printf oui > "$DOSSIER/demandes/${D%.json}.reponse"; wait $HOOK
verifie "autoriser" "$(jq -r .hookSpecificOutput.decision.behavior "$HOME/sortie")" allow
etat "après l'accord" working
demande Bash; printf non > "$DOSSIER/demandes/${D%.json}.reponse"; wait $HOOK
verifie "refuser" "$(jq -r .hookSpecificOutput.decision.behavior "$HOME/sortie")" deny
demande Bash; envoie PostToolUse; wait $HOOK
verifie "répondu dans le terminal : silence" "$(cat "$HOME/sortie")" ""
demande AskUserQuestion; wait $HOOK
verifie "question : laissée au terminal" "$(cat "$HOME/sortie")$D" ""
verifie "demandes effacées" "$(ls "$DOSSIER/demandes" | wc -l | tr -d ' ')" 0
# Hooks d'une ancienne version : délai trop court.
jq '.hooks.PermissionRequest[0].hooks[0].timeout = 5' "$CONF" > "$CONF.n" && mv "$CONF.n" "$CONF"
"$BIN" --demo & APP=$!; sleep 2; kill $APP; wait $APP 2>/dev/null || true
verifie "anciens hooks mis à jour" "$(jq '.hooks.PermissionRequest[0].hooks[0].timeout' "$CONF")" 600

envoie SessionEnd; verifie "fermeture" "$([[ -e "$ETAT" ]] && echo reste || echo parti)" parti
echo 'pas du json' | sh -c "$CMD"

"$BIN" --claude-retirer
verifie "désinstallation" "$(jq -S . "$CONF")" "$AVANT"
echo '{ cassé' > "$CONF"
if "$BIN" --claude-installer 2>/dev/null; then echo "ÉCHEC : JSON invalide accepté"; exit 1; fi
verifie "JSON invalide laissé intact" "$(cat "$CONF")" "{ cassé"
