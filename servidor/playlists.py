"""Arma playlists .m3u escogidas a mano (Navidrome las importa al escanear).
Lee revision/biblioteca.json; escribe playlists/*.m3u con rutas relativas a la música."""
import json, os, re, sys, unicodedata
sys.stdout.reconfigure(encoding="utf-8")
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = "/srv/datos/musica/"
# Cada playlist: "Título~Artista" separados por | o por salto de línea.
# (Las listas reales no se incluyen en el repo público; esto es un ejemplo.)
LISTAS = {
"Ejemplo": """Canción Uno~Artista A|Canción Dos~Artista B
Canción Tres~Artista C""",
}

def n(s):
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    return " ".join(re.sub(r"[^a-z0-9]+", " ", s).split())

LIB = [x for x in json.load(open(os.path.join(HERE, "revision", "biblioteca.json"), encoding="utf-8"))
       if x["path"].startswith(ROOT)]

def find(t, a):
    t, a = n(t), n(a)
    c = [x for x in LIB if a in n(x["a"]) and (n(x["t"]) == t or re.search(r"\b" + re.escape(t) + r"\b", n(x["t"])))]
    # exacta, de estudio, mp3 antes que wma, duración normal
    c.sort(key=lambda x: (n(x["t"]) != t, "en vivo" in n(x["t"]), not 90 <= x["s"] <= 420,
                          x["path"].lower().endswith(".wma"), len(x["t"])))
    return c[0] if c else None

for name, txt in LISTAS.items():
    got, miss, seen = [], [], set()
    for item in re.split(r"[|\n]", txt):
        t, a = item.strip().rsplit("~", 1)
        x = find(t, a)
        if not x: miss.append(item)
        elif x["path"] not in seen: seen.add(x["path"]); got.append((item, x))
    os.makedirs(os.path.join(HERE, "playlists"), exist_ok=True)
    with open(os.path.join(HERE, "playlists", name + ".m3u"), "w", encoding="utf-8", newline="\n") as f:
        f.write("#EXTM3U\n#PLAYLIST:" + name + "\n" + "".join(x["path"][len(ROOT):] + "\n" for _, x in got))
    print(f"{name}: {len(got)} canciones, {sum(x['s'] for _, x in got)//60} min | faltan: {miss}")
    for i, x in got:
        if n(i.rsplit('~',1)[0]) != n(x["t"]) or not 90 <= x["s"] <= 420: print("   ?", i, "->", x["t"], "·", x["a"], x["s"])
