"""Identifica canciones por el sonido (huella de AcoustID, como Shazam).
No cambia nada: imprime una línea JSON por archivo.

  ACOUSTID_KEY=xxxx python identificar.py lista.json > identificadas.jsonl
(lista.json: rutas de la laptop; necesita fpcalc de Chromaprint)
"""
import json
import os
import subprocess
import sys
import time
import urllib.parse
import urllib.request

KEY = os.environ["ACOUSTID_KEY"]


def fingerprint(path):
    out = subprocess.run(["fpcalc", "-json", "-length", "120", path],
                         capture_output=True, text=True, timeout=120)
    d = json.loads(out.stdout)
    return int(d["duration"]), d["fingerprint"]


def lookup(duration, fp):
    data = urllib.parse.urlencode({
        "client": KEY, "meta": "recordings releasegroups", "duration": duration, "fingerprint": fp,
    }).encode()
    req = urllib.request.Request("https://api.acoustid.org/v2/lookup", data=data,
                                 headers={"User-Agent": "rm-music-tagger/1.0"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def best(res):
    for r in sorted(res.get("results", []), key=lambda x: -x.get("score", 0)):
        if r.get("score", 0) < 0.6:
            break
        for rec in r.get("recordings", []):
            if rec.get("title") and rec.get("artists"):
                artist = "".join(a["name"] + a.get("joinphrase", "") for a in rec["artists"])
                album = ""
                for g in rec.get("releasegroups", []) or []:
                    if g.get("title"):
                        album = g["title"]
                        break
                return {"title": rec["title"], "artist": artist, "album": album, "score": round(r["score"], 2)}
    return None


def main():
    paths = json.load(open(sys.argv[1], encoding="utf-8"))
    for p in paths:
        out = {"path": p}
        try:
            dur, fp = fingerprint(p)
            time.sleep(0.4)  # AcoustID: máximo 3 consultas por segundo
            out["match"] = best(lookup(dur, fp))
        except Exception as e:
            out["error"] = str(e)[:200]
        print(json.dumps(out, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
