#!/usr/bin/python3 -I
"""Remplace l'API de Claude par un scénario fixe, pour tester le vrai Claude Code sans compte ni réseau.

Usage : faux-modele.py <port>. À lancer avec ANTHROPIC_BASE_URL=http://127.0.0.1:<port>.
"""
import json, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ETAPES = [
    ("Bash", {"command": "ls", "description": "Lister le dossier"}),
    ("Bash", {"command": "touch a-repondre.txt", "description": "Créer un fichier vide"}),
    ("Bash", {"command": "touch b-accepter.txt", "description": "Créer un fichier vide"}),
    ("Bash", {"command": "touch c-refuser.txt", "description": "Créer un fichier vide"}),
    ("Write", {"file_path": "@DOSSIER@/d-note.txt", "content": "bonjour\n"}),
    ("AskUserQuestion", {"questions": [{"question": "Quelle couleur ?", "header": "Couleur", "multiSelect": False,
        "options": [{"label": "Bleu", "description": "Froid"}, {"label": "Rouge", "description": "Chaud"}]}]}),
    ("Bash", {"command": "ls dossier-absent", "description": "Commande qui échoue"}),
]

# Mot-clé du message -> réponses successives ; une liste = plusieurs outils demandés à la fois.
SCENARIOS = {
    "SCENARIO": ETAPES,
    "LONGUE": [("Bash", {"command": "sleep 7 && touch longue.txt", "description": "Commande longue"})],
    "TARDIVE": [("Bash", {"command": "touch b-accepter.txt && sleep 6", "description": "Commande longue"})],
    "DOUBLE": [[("Bash", {"command": "touch un.txt", "description": "Un"}),
                ("Bash", {"command": "touch deux.txt", "description": "Deux"})]],
    "PLANIFIER": [("ExitPlanMode", {"plan": "## Plan\n1. Rien"})],
}


class Serveur(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def envoyer(self, code, corps, type_="application/json"):
        corps = corps.encode()
        self.send_response(code)
        self.send_header("content-type", type_)
        self.send_header("content-length", str(len(corps)))
        self.end_headers()
        self.wfile.write(corps)

    def do_HEAD(self):
        self.envoyer(200, "")

    def do_GET(self):
        self.envoyer(404, '{"type":"error","error":{"type":"not_found_error","message":"scénario"}}')

    def do_POST(self):
        demande = json.loads(self.rfile.read(int(self.headers.get("content-length", 0))) or b"{}")
        if "count_tokens" in self.path:
            return self.envoyer(200, '{"input_tokens":10}')
        if "/v1/messages" not in self.path:
            return self.envoyer(404, "{}")
        blocs, dernier = [], ""
        for m in demande.get("messages", []):
            contenu = m["content"] if isinstance(m["content"], list) else [{"type": "text", "text": m["content"]}]
            blocs += contenu
            if m["role"] == "user":
                dernier = " ".join(b.get("text", "") for b in contenu if b.get("type") == "text") or dernier
        texte = " ".join(b.get("text", "") for b in blocs if b.get("type") == "text")
        if "PANNE" in dernier:
            return self.envoyer(400, '{"type":"error","error":{"type":"invalid_request_error","message":"panne simulée"}}')
        faits = sum(b.get("type") == "tool_result" for b in blocs)
        outils = {o.get("name") for o in demande.get("tools", [])}
        etapes = next((e for mot, e in SCENARIOS.items() if mot in texte), []) if "Bash" in outils else []
        contenu, fin = [({"type": "text", "text": ""}, {"type": "text_delta", "text": "Terminé."})], "end_turn"
        if faits < len(etapes):
            dossier = texte.split("DOSSIER=", 1)[1].split()[0].rstrip('"') if "DOSSIER=" in texte else "/tmp"
            appels = etapes[faits] if isinstance(etapes[faits], list) else [etapes[faits]]
            contenu, fin = [], "tool_use"
            for i, (nom, entree) in enumerate(appels):
                contenu.append(({"type": "tool_use", "id": "toolu_test%02d%02d" % (faits, i), "name": nom, "input": {}},
                                {"type": "input_json_delta",
                                 "partial_json": json.dumps(entree).replace("@DOSSIER@", dossier)}))
        usage = {"input_tokens": 10, "output_tokens": 5}
        message = {"id": "msg_test%d" % faits, "type": "message", "role": "assistant", "content": [],
                   "model": demande.get("model", "test"), "stop_reason": None, "stop_sequence": None, "usage": usage}
        if not demande.get("stream"):
            plein = [dict(b, input=json.loads(d["partial_json"])) if fin == "tool_use" else dict(b, text=d["text"])
                     for b, d in contenu]
            return self.envoyer(200, json.dumps(dict(message, content=plein, stop_reason=fin)))
        evs = [{"type": "message_start", "message": message}]
        for i, (bloc, delta) in enumerate(contenu):
            evs += [{"type": "content_block_start", "index": i, "content_block": bloc},
                    {"type": "content_block_delta", "index": i, "delta": delta},
                    {"type": "content_block_stop", "index": i}]
        evs += [{"type": "message_delta", "delta": {"stop_reason": fin, "stop_sequence": None}, "usage": usage},
                {"type": "message_stop"}]
        self.envoyer(200, "".join("event: %s\ndata: %s\n\n" % (e["type"], json.dumps(e)) for e in evs), "text/event-stream")


ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Serveur).serve_forever()
