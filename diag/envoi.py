# TEMPORAIRE. Publie en continu la fin d'un fichier : les journaux de la CI se perdent quand la machine se fige.
import json, os, sys, time, urllib.request
nom, fichier = sys.argv[1:]
base = "%s/repos/%s/check-runs" % (os.environ["GITHUB_API_URL"], os.environ["GITHUB_REPOSITORY"])
def api(methode, url, texte):
    corps = dict(name=nom, head_sha=os.environ["GITHUB_SHA"], status="completed", conclusion="neutral",
                 output=dict(title=nom, summary="diagnostic", text=texte[-60000:]))
    r = urllib.request.Request(url, json.dumps(corps).encode(), method=methode, headers={
        "Authorization": "Bearer " + os.environ["GH_TOKEN"], "Accept": "application/vnd.github+json"})
    return json.load(urllib.request.urlopen(r, timeout=5))
url = base + "/%d" % api("POST", base, "départ")["id"]
open(fichier + ".pret", "w").close()
debut = time.time()
while time.time() - debut < 330:
    try:
        with open(fichier) as f: api("PATCH", url, time.strftime("%T") + "\n" + f.read())
    except Exception as x: print(repr(x), flush=True)
    time.sleep(0.15)
