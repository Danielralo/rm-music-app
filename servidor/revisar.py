"""Revisa las etiquetas de toda la música contra Deezer y propone arreglos.
Corre en la PC (no toca la laptop): lee etiquetas.jsonl, escribe revision/.

  python revisar.py buscar      -> consulta Deezer (se puede cortar y seguir)
  python revisar.py proponer    -> revision/cambios.json + revision/reporte.md

Reglas (conservadoras):
  * quita basura del título: [Official Audio], (Video Oficial), .com, (2017)…
  * "Artista - Canción" metido en el título -> solo la canción
  * título y artista al revés -> se invierten (si Deezer lo confirma)
  * MAYÚSCULAS / sin acentos -> como lo escribe Deezer (solo si es la misma
    canción, mismas palabras)
  * sin artista -> el de la carpeta, o el de Deezer
  * no cambia una canción por otra distinta
"""
import json
import os
import re
import sys
import time
import unicodedata
import urllib.parse
import urllib.request
from collections import defaultdict
from difflib import SequenceMatcher

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "revision")
CACHE = os.path.join(OUT, "deezer.json")
ROOTS = ("/srv/datos/musica/", "/srv/datos/otra-biblioteca/")


# ---------------------------------------------------------------- texto
def norm(s):
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    s = re.sub(r"[^a-z0-9]+", " ", s)
    return " ".join(s.split())


def sim(a, b):
    a, b = norm(a), norm(b)
    if not a or not b:
        return 0.0
    if a == b:
        return 1.0
    return SequenceMatcher(None, a, b).ratio()


JUNK_WORDS = (r"official|oficial|video|v[ií]deo|audio|lyrics?|letra|visuali[sz]er|exclusiv[oa]|estreno|"
              r"hd|hq|4k|explicit|en exclusiva|corridos ?420|\d{4}|www\.|\.com|\.net|\.mx|mp3|"
              r"download|descargar|con letra|cover art|clip oficial|music video")
BRACKET_JUNK = re.compile(r"\s*[\(\[\{][^\)\]\}]*(?:" + JUNK_WORDS + r")[^\)\]\}]*[\)\]\}]", re.I)
TAIL_JUNK = re.compile(r"\s*[-–|]\s*(?:\d{4}\s*)?(?:exclusiv\w*|estreno|exclu|en vivo exclusivo|official.*|oficial.*)\s*$", re.I)
SITE = re.compile(r"\s*\(?\b[\w-]+\.(?:com|net|mx|org)\b\)?", re.I)
LEAD_NUM = re.compile(r"^\s*(?:\d{1,3}\s*(?:[._)]\s*|\s+-\s+|-\s*)|0\d\s+)(?=[A-Za-zÁÉÍÓÚÑáéíóúñ¿¡])")
WORD_JUNK = re.compile(r"\s+(?:exclusiv[oa]|estreno|en exclusiva)\s*$", re.I)
NOKIA = re.compile(r"[:\s]*nokia[:\s]*", re.I)
PISTA = re.compile(r"^\s*(?:\d+\s*)?(?:pista|track)\s*\d+\s*$", re.I)


LABELS = re.compile(r"\s+(?:twiins music(?: group)?|del records|rancho humilde|lumbre music|rico o muerto music|"
                    r"afinarte music|jg records|(?:19|20)\d\d)\s*$", re.I)
JUNK_ARTIST = re.compile(r":::|facebook|www\.|\.com|contact|https?:", re.I)


def clean_artist(a):
    """"...::::: Lobo Dj :::::... contactanos facebook:victor.123- los plebes del rancho" -> "Los Plebes Del Rancho"."""
    if not a or not JUNK_ARTIST.search(a):
        return a
    m = re.search(r"(?:facebook|contact\w*)\S*\d+\s*[-:]*\s*(.+)$", a, re.I)
    rest = m.group(1) if m else ""
    rest = re.sub(r"[:.]{2,}|\bwww\.\S+|\S+\.com\S*", " ", rest)
    rest = " ".join(rest.split()).strip(" -:/")
    rest = re.sub(r"\s+(?:del|de|y|ft\.?)$", "", rest, flags=re.I)  # cortado a la mitad
    rest = re.sub(r"\bFt\.", "ft.", rest)
    return title_case(rest) if rest and rest == rest.lower() else rest


def clean_title(t, track=None):
    o = t
    # "12 Laura" con pista 12: el número es la pista, no parte del título
    m = re.match(r"^\s*(\d{1,3})\s+(?=[A-Za-zÁÉÍÓÚÑáéíóúñ¿¡])", t)
    if m and track and m.group(1).lstrip("0") == str(track).split("/")[0].lstrip("0"):
        t = t[m.end():]
    t = re.sub(r"\s+\|\s+.*$", "", t)  # "Canción | Álbum"
    t = re.sub(r"\((en vivo|live)[^)]*\)", lambda m: "(En Vivo)", t, flags=re.I)  # (En Vivo 2015) -> (En Vivo)
    t = BRACKET_JUNK.sub("", t)
    t = LABELS.sub("", t)
    t = TAIL_JUNK.sub("", t)
    t = WORD_JUNK.sub("", t)
    t = SITE.sub("", t)
    t = re.sub(r"\(\s*\)|\[\s*\]", "", t)
    t = re.sub(r"\s{2,}", " ", t).strip(" -_|")
    t = LEAD_NUM.sub("", t)
    t = t.strip(" -_|\"'")
    return t if t else o.strip()


def is_garbage_title(t):
    t2 = NOKIA.sub("", t or "").strip(" :()[]-_0123456789")
    return not t2 or bool(PISTA.match(t or "")) or bool(re.fullmatch(r"\d+", (t or "").strip()))


def folder_artist(path):
    for r in ROOTS:
        if path.startswith(r):
            rest = path[len(r):].split("/")
            return rest[0] if len(rest) > 1 else ""
    return ""


def file_title(path):
    name = os.path.splitext(os.path.basename(path))[0]
    return clean_title(name)


SMALL = {"de", "del", "la", "las", "el", "los", "y", "e", "o", "u", "a", "en", "con", "por", "para",
         "que", "mi", "mis", "tu", "tus", "su", "sus", "se", "me", "te", "lo", "le", "al", "un", "una", "ft.", "feat.", "x"}


def title_case(s):
    words = s.lower().split(" ")
    out = []
    for i, w in enumerate(words):
        if i > 0 and w in SMALL:
            out.append(w)
        else:
            out.append(w[:1].upper() + w[1:])
    return " ".join(out)


def better_form(orig, dz):
    """¿La forma de Deezer arregla algo (mayúsculas o acentos)? Si no, se deja la original."""
    if not dz or norm(orig) != norm(dz):
        return False
    if is_caps(orig) and not is_caps(dz):
        return True
    accents = lambda x: sum(1 for c in x if ord(c) > 127)
    return accents(dz) > accents(orig)


def pick(orig, dz, fix_spelling=0.86):
    """El texto original, salvo que Deezer lo escriba mejor (acentos, mayúsculas)
    o corrija una falta pequeña. Nunca lo cambia por algo distinto."""
    if not dz:
        return orig
    if not orig:
        return dz
    if norm(orig) == norm(dz):
        return dz if better_form(orig, dz) else orig
    return dz if sim(orig, dz) >= fix_spelling and not is_caps(dz) else orig


def fix_case(s):
    s = s.strip(" ,;-")
    if is_caps(s) or (s == s.lower() and any(c.isalpha() for c in s)):
        return title_case(s)
    return s


def is_caps(s):
    letters = [c for c in s if c.isalpha()]
    return len(letters) >= 4 and all(c.isupper() for c in letters)


# ---------------------------------------------------------------- Deezer
_cache = None
_last = [0.0]
import threading
_rate = threading.Lock()


def cache():
    global _cache
    if _cache is None:
        try:
            _cache = json.load(open(CACHE, encoding="utf-8"))
        except (FileNotFoundError, ValueError):
            _cache = {}
    return _cache


def save_cache():
    os.makedirs(OUT, exist_ok=True)
    tmp = CACHE + ".tmp"
    json.dump(dict(cache()), open(tmp, "w", encoding="utf-8"), ensure_ascii=False)
    os.replace(tmp, CACHE)


def deezer(q):
    c = cache()
    if q in c:
        return c[q]
    # máximo ~8 consultas por segundo entre todos los hilos (Deezer permite 50 cada 5 s)
    with _rate:
        wait = 0.125 - (time.time() - _last[0])
        if wait > 0:
            time.sleep(wait)
        _last[0] = time.time()
    url = "https://api.deezer.com/search?limit=10&q=" + urllib.parse.quote(q)
    for attempt in range(4):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "rm-music-tagger/1.0"})
            with urllib.request.urlopen(req, timeout=15) as r:
                data = json.load(r)
            if "error" in data:
                time.sleep(2 + attempt * 3)  # límite de consultas: esperar
                continue
            res = [{"title": d.get("title", ""), "short": d.get("title_short", ""),
                    "artist": d.get("artist", {}).get("name", ""), "album": d.get("album", {}).get("title", ""),
                    "secs": d.get("duration", 0)} for d in data.get("data", [])]
            c[q] = res
            return res
        except Exception:
            time.sleep(2 + attempt * 3)
    return None  # sin respuesta: no se guarda, se reintenta otro día


def artist_parts(a):
    return [p for p in re.split(r"\s*(?:,|&|/|;| feat\.? | ft\.? | x | y | con )\s*", a or "", flags=re.I) if p.strip()]


def artist_sim(tag, dz):
    best = sim(tag, dz)
    for p in artist_parts(tag):
        best = max(best, sim(p, dz))
    return best


def best_match(results, title, artist, secs):
    """La canción de Deezer que mejor coincide (o None)."""
    best, score = None, 0.0
    for r in results or []:
        ts = max(sim(title, r["short"]), sim(title, r["title"]))
        as_ = artist_sim(artist, r["artist"]) if artist else 0.75
        if ts < 0.78 or as_ < 0.7:
            continue
        s = ts * 0.6 + as_ * 0.4
        if secs and r["secs"] and abs(secs - r["secs"]) <= 8:
            s += 0.05
        if s > score:
            best, score = r, s
    return best, score


def queries(rec):
    t, a = rec["ctitle"], rec["cartist"]
    qs = []
    if t and a:
        qs.append(("normal", t, a, f'artist:"{a}" track:"{t}"'))
        qs.append(("invertido", a, t, f'artist:"{t}" track:"{a}"'))
    if " - " in rec["title"]:
        left, right = [x.strip() for x in rec["title"].split(" - ", 1)]
        qs.append(("guion", clean_title(right), left, f'artist:"{left}" track:"{clean_title(right)}"'))
        qs.append(("guion2", clean_title(left), right, f'artist:"{right}" track:"{clean_title(left)}"'))
    if t:
        qs.append(("libre", t, a, f"{a} {t}".strip()))
        if a:
            qs.append(("invertido", a, t, f"{a} {t}".strip()))  # misma consulta, al revés
    return qs


# ---------------------------------------------------------------- pasos
def load():
    rows = [json.loads(l) for l in open(os.path.join(HERE, "etiquetas.jsonl"), encoding="utf-8")]
    for r in rows:
        r.setdefault("title", "")
        r.setdefault("artist", "")
        fa = folder_artist(r["path"])
        t = r["title"]
        if is_garbage_title(t):
            ft = file_title(r["path"])
            t = "" if is_garbage_title(ft) else ft
        r["ctitle"] = clean_title(t, r.get("tracknumber")) if t else ""
        a = clean_artist(r["artist"])
        if not a or JUNK_ARTIST.search(a) or a.lower() in ("artista desconocido", "unknown artist", "desconocido", "various artists"):
            a = fa
        r["cartist"] = a.strip()
        r["folder_artist"] = fa
    return rows


def _one(r):
    for kind, t, a, q in queries(r):
        res = deezer(q)
        if res and best_match(res, t, a, r.get("secs"))[0]:
            break  # ya encontró; no gastar más consultas


def buscar():
    from concurrent.futures import ThreadPoolExecutor
    rows = load()
    t0 = time.time()
    with ThreadPoolExecutor(6) as ex:
        for done, _ in enumerate(ex.map(_one, rows), 1):
            if done % 200 == 0:
                save_cache()
                el = time.time() - t0
                print(f"{done}/{len(rows)}  ({el/60:.1f} min, faltan ~{el/done*(len(rows)-done)/60:.0f} min)", flush=True)
    save_cache()
    print("listo", flush=True)


def proponer():
    rows = load()
    changes = []
    unknown = []
    artist_count = defaultdict(int)
    for r in rows:
        for part in {norm(r["cartist"])} | {norm(x) for x in artist_parts(r["cartist"])}:
            artist_count[part] += 1
    for r in rows:
        found = None
        for kind, t, a, q in queries(r):
            res = cache().get(q)
            m, sc = best_match(res, t, a, r.get("secs"))
            if m:
                found = (kind, m)
                break
        new_t, new_a = r["ctitle"], r["cartist"]
        why = []
        if found:
            kind, m = found
            # "(Album Version)", "(Remastered)"… solo si el original ya traía paréntesis
            dz_t = m["title"] if "(" in r["ctitle"] and sim(r["ctitle"], m["title"]) >= sim(r["ctitle"], m["short"]) else m["short"]
            if kind == "invertido":
                # lo que decía "artista" es el título y viceversa
                new_t = pick(clean_title(r["cartist"]), m["short"])
                old_a = r["ctitle"]
                new_a = pick(old_a, m["artist"]) if artist_sim(old_a, m["artist"]) >= 0.85 else m["artist"]
                why.append("título y artista estaban al revés")
            elif kind in ("guion", "guion2"):
                # "Artista - Canción" en el título
                part = [x for x in queries(r) if x[0] == kind][0][1]
                new_t = pick(part, m["short"])
                if not r["artist"] or artist_sim(r["artist"], m["artist"]) < 0.7:
                    new_a = m["artist"]
                why.append("el artista venía pegado en el título")
            else:
                # misma canción: tomar cómo lo escribe Deezer solo si son las mismas palabras
                new_t = pick(r["ctitle"], dz_t, fix_spelling=1.1)
                if new_t == r["ctitle"]:
                    new_t = pick(r["ctitle"], m["short"], fix_spelling=1.1)
                if not r["artist"] or r["artist"].lower() == "artista desconocido":
                    new_a = m["artist"] if not r["cartist"] else r["cartist"]
                elif better_form(r["artist"], m["artist"]):
                    new_a = m["artist"]
        if not found and r["ctitle"]:
            unknown.append(r)
            # "Grupo Firme | El Peña": el título es un artista que tienes mucho y
            # el "artista" no es nadie de tu biblioteca -> al revés
            if (artist_count[norm(r["ctitle"])] >= 4 and artist_count[norm(r["cartist"])] <= 2
                    and norm(r["ctitle"]) != norm(r["cartist"])):
                new_t, new_a = clean_title(r["cartist"]), r["ctitle"]
                why.append("título y artista estaban al revés")
        # mayúsculas que Deezer no arregló
        if new_t and not is_caps(new_t):
            new_t = re.sub(r"\b(DEL|DE|LA|EL|LOS|LAS|EN|CON|POR|QUE|MI|TU)\b(?=\s+[A-ZÁÉÍÓÚÑ]?[a-záéíóúñ])",
                           lambda m: m.group(0).capitalize(), new_t)
        if len(new_t) > 3 and (is_caps(new_t) or (new_t == new_t.lower() and any(c.isalpha() for c in new_t))):
            new_t = title_case(new_t)
            why.append("estaba en MAYÚSCULAS")
        if new_a and len(new_a) > 3 and new_a != r["artist"] or is_caps(new_a or ""):
            new_a = fix_case(new_a)
        if r["ctitle"] != r["title"] and not why:
            why.append("basura en el título" if r["title"] else "no tenía título")
        if not r["artist"] and new_a:
            why.append("no tenía artista")
        if new_t and new_t != r["title"] and norm(new_t) != norm(r["title"]) and not why:
            why.append("nombre corregido")
        if new_t and (new_t != r["title"]) or (new_a and new_a != r["artist"]):
            if not new_t:
                continue
            if new_t != r["title"] and norm(new_t) == norm(r["title"]) and not why:
                why.append("acentos / mayúsculas")
            changes.append({"path": r["path"], "old_title": r["title"], "old_artist": r["artist"],
                            "title": new_t, "artist": new_a or r["artist"], "why": why,
                            "deezer": bool(found)})
    # identificadas por el sonido (AcoustID): mandan sobre todo lo demás
    ident = {}
    f = os.path.join(HERE, "identificadas.jsonl")
    if os.path.exists(f):
        for l in open(f, encoding="utf-8"):
            d = json.loads(l)
            m = d.get("match")
            if m and m.get("score", 0) >= 0.8:
                ident[d["path"]] = m
    changes = [c for c in changes if c["path"] not in ident]
    for r in rows:
        m = ident.get(r["path"])
        if m:
            changes.append({"path": r["path"], "old_title": r["title"], "old_artist": r["artist"],
                            "title": m["title"], "artist": m["artist"], "why": ["identificada por el sonido"],
                            "deezer": False})
            r["ctitle"], r["cartist"] = m["title"], m["artist"]
    garbage = [r for r in rows if not r["ctitle"] or (NOKIA.search(r["title"] or "") and r["path"] not in ident)
               or (re.fullmatch(r"\d+", r["title"] or "") and r["path"] not in ident)]
    trash, review, groups = repetidas(rows, {c["path"]: c for c in changes})
    # "Pista 14": no suenan (pedido explícito) -> papelera
    pista = [r for r in rows if PISTA.match(r["title"] or "") or
             PISTA.match(os.path.splitext(os.path.basename(r["path"]))[0])]
    in_trash = {d["path"] for d in trash}
    for r in pista:
        if r["path"] not in in_trash:
            trash.append({"path": r["path"], "title": r["title"] or os.path.basename(r["path"]),
                          "artist": r["artist"] or r["folder_artist"], "kept": "(Pista sin sonido)"})
    review = [p for p in review if p not in {r["path"] for r in pista}]
    garbage = [r for r in garbage if r not in pista]
    trashed = {d["path"] for d in trash}
    plan = {"tags": [c for c in changes if c["path"] not in trashed], "trash": trash, "review": review}
    os.makedirs(OUT, exist_ok=True)
    json.dump(plan, open(os.path.join(OUT, "plan.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    reporte(rows, changes, trash, groups, garbage)
    os.makedirs(OUT, exist_ok=True)
    json.dump(changes, open(os.path.join(OUT, "cambios.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    json.dump([r["path"] for r in garbage], open(os.path.join(OUT, "sin_nombre.json"), "w", encoding="utf-8"),
              ensure_ascii=False, indent=1)
    # resumen
    by = defaultdict(int)
    for c in changes:
        for w in c["why"] or ["acentos / mayúsculas"]:
            by[w] += 1
    print(f"{len(rows)} canciones · {len(changes)} con cambios · {len(garbage)} sin nombre posible · "
          f"{len(unknown)} no encontradas en Deezer")
    for k, v in sorted(by.items(), key=lambda x: -x[1]):
        print(f"  {v:5}  {k}")


# ---------------------------------------------------------------- repetidas
AUDIO_RANK = {".flac": 3, ".m4a": 2, ".mp3": 2, ".ogg": 2, ".opus": 2, ".wma": 0, ".wav": 1}


def keeper_score(r):
    ext = os.path.splitext(r["path"])[1].lower()
    in_album = "/sencillos/" not in r["path"].lower()
    tidy = same_artist(r.get("folder_artist", ""), r.get("fa", "")) if r.get("fa") else False
    return (not unknown_artist(r.get("fa", ""), r.get("ft", "")), AUDIO_RANK.get(ext, 1), tidy, bool(r.get("cover")), in_album, bool(r.get("album")), -len(r["path"]))


def unknown_artist(a, t=""):
    n = norm(a)
    return (not n or n in ("artista desconocido", "unknown artist", "desconocido") or n.isdigit()
            or (t and n == norm(t)))


def same_artist(a, b):
    pa = {norm(x) for x in artist_parts(a)} | {norm(a)}
    pb = {norm(x) for x in artist_parts(b)} | {norm(b)}
    return bool(pa & pb) or sim(a, b) >= 0.85


def repetidas(rows, changes):
    """Misma canción (mismo título y duración parecida). Si es el mismo artista
    se queda la mejor copia; si son artistas distintos, a la playlist."""
    final = []
    for r in rows:
        c = changes.get(r["path"])
        t = c["title"] if c else (r["ctitle"] or r["title"])
        a = c["artist"] if c else (r["cartist"] or r["artist"])
        if t:
            final.append(dict(r, ft=t, fa=a))
    by_title = defaultdict(list)
    for r in final:
        by_title[norm(r["ft"])].append(r)
    trash, review, groups = [], [], []
    for key, items in by_title.items():
        if len(items) < 2 or len(key) < 2:
            continue
        # agrupar por duración (±12 s): misma grabación
        items.sort(key=lambda r: r.get("secs") or 0)
        clusters, cur = [], [items[0]]
        for r in items[1:]:
            if abs((r.get("secs") or 0) - (cur[0].get("secs") or 0)) <= 12:
                cur.append(r)
            else:
                clusters.append(cur)
                cur = [r]
        clusters.append(cur)
        for cl in clusters:
            if len(cl) < 2:
                continue
            # dentro del grupo: por artista
            left = sorted(cl, key=keeper_score, reverse=True)
            kept = []
            for r in left:
                twin = next((k for k in kept if same_artist(k["fa"], r["fa"])
                             or unknown_artist(r["fa"], r["ft"]) or unknown_artist(k["fa"], k["ft"])), None)
                if twin:
                    trash.append({"path": r["path"], "title": r["ft"], "artist": r["fa"], "kept": twin["path"]})
                else:
                    kept.append(r)
            if len(kept) > 1:
                review.extend(k["path"] for k in kept)
                groups.append([(k["ft"], k["fa"], k["path"]) for k in kept])
    return trash, review, groups


def short(p):
    for r in ROOTS:
        if p.startswith(r):
            return p[len(r):]
    return p


def reporte(rows, changes, trash, groups, garbage):
    L = ["# Revisión de la música", "",
         f"- **{len(rows)}** canciones revisadas",
         f"- **{len(changes)}** con nombre arreglado",
         f"- **{len(trash)}** repetidas del mismo artista → papelera (30 días)",
         f"- **{len(groups)}** canciones repetidas con artistas distintos → playlist *Repetidas para revisar*",
         f"- **{len(garbage)}** sin nombre posible (\"Pista 14\", \"nokia\") → se dejan igual", ""]
    by = defaultdict(list)
    for c in changes:
        by[(c["why"] or ["acentos / mayúsculas"])[0]].append(c)
    for why, cs in sorted(by.items(), key=lambda x: -len(x[1])):
        L += [f"## {why} ({len(cs)})", "", "| Antes | Después |", "|---|---|"]
        for c in cs:
            L.append(f"| {c['old_title'] or '—'} · {c['old_artist'] or '—'} | **{c['title']}** · {c['artist']} |")
        L.append("")
    L += [f"## Repetidas a la papelera ({len(trash)})", "", "| Se borra | Se queda |", "|---|---|"]
    for d in trash:
        L.append(f"| {short(d['path'])} | {short(d['kept'])} |")
    L += ["", f"## Repetidas con artistas distintos ({len(groups)})", ""]
    for g in groups:
        L.append("- " + "  ·  ".join(f"**{t}** — {a}" for t, a, _ in g))
    L += ["", f"## Sin nombre posible ({len(garbage)})", ""]
    for r in garbage:
        L.append(f"- {short(r['path'])}  ·  {r['artist'] or '—'}")
    open(os.path.join(OUT, "reporte.md"), "w", encoding="utf-8").write("\n".join(L))


if __name__ == "__main__":
    {"buscar": buscar, "proponer": proponer}[sys.argv[1]]()
