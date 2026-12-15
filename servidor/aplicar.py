"""Aplica en la laptop lo que propuso revisar.py (plan.json).
Corre dentro de un contenedor con las mismas rutas que la papelera:
  /music = /srv/datos/musica   /otra = /srv/datos/otra-biblioteca   /trash = papelera

  python aplicar.py plan.json            -> aplica
  python aplicar.py --deshacer log.json  -> regresa las etiquetas como estaban

* etiquetas: título y artista (mp3, m4a, flac, ogg, wma)
* repetidas del mismo artista: a la papelera (30 días, se restauran desde la app)
* repetidas de artistas distintos: playlist "Repetidas para revisar" (.m3u)
"""
import json
import os
import shutil
import sys
import time
from datetime import datetime

import mutagen

MAP = {"/srv/datos/musica/": "/music/", "/srv/datos/otra-biblioteca/": "/otra/"}
TRASH = "/trash"
SIDE_EXTS = (".lrc", ".txt")


def local(p):
    for host, cont in MAP.items():
        if p.startswith(host):
            return cont + p[len(host):]
    raise ValueError(f"ruta fuera de la música: {p}")


def root_of(p):
    return "/music" if p.startswith("/music/") else "/otra"


def read_tags(f, wma):
    if wma:
        g = lambda k: str(f.tags.get(k, [""])[0]) if f.tags and f.tags.get(k) else ""
        return {"title": g("Title"), "artist": g("Author")}
    g = lambda k: (f.tags.get(k) or [""])[0] if f.tags else ""
    return {"title": g("title"), "artist": g("artist")}


def write_tags(path, title, artist):
    wma = path.lower().endswith(".wma")
    f = mutagen.File(path, easy=not wma)
    if f is None:
        raise ValueError("formato no reconocido")
    if f.tags is None:
        f.add_tags()
    old = read_tags(f, wma)
    if wma:
        if title:
            f.tags["Title"] = [title]
        if artist:
            f.tags["Author"] = [artist]
    else:
        if title:
            f.tags["title"] = [title]
        if artist:
            f.tags["artist"] = [artist]
    f.save()
    return old


def to_trash(path, i, title, artist):
    root = root_of(path)
    rel = os.path.relpath(path, root)
    stamp = datetime.now().strftime("%Y-%m-%d_%H%M%S") + f"_{i:04d}"
    dst = os.path.join(TRASH, stamp, rel)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.move(path, dst)
    stem = os.path.splitext(path)[0]
    for ext in SIDE_EXTS:
        if os.path.isfile(stem + ext):
            shutil.move(stem + ext, os.path.splitext(dst)[0] + ext)
    with open(os.path.join(TRASH, stamp, ".info.json"), "w", encoding="utf-8") as f:
        json.dump({"user": "revisión", "song_id": "", "file": rel, "root": root, "date": stamp,
                   "title": title, "artist": artist}, f, ensure_ascii=False)


def write_m3u(root, name, paths):
    if not paths:
        return
    out = os.path.join(root, f"{name}.m3u")
    with open(out, "w", encoding="utf-8") as f:
        f.write("#EXTM3U\n")
        for p in paths:
            f.write(os.path.relpath(p, root) + "\n")
    print(f"playlist: {out} ({len(paths)} canciones)")


def apply(plan_file):
    plan = json.load(open(plan_file, encoding="utf-8"))
    log = {"tags": []}
    ok = bad = 0
    for c in plan.get("tags", []):
        p = local(c["path"])
        if not os.path.isfile(p):
            continue
        try:
            old = write_tags(p, c["title"], c["artist"])
            log["tags"].append({"path": p, "old": old})
            ok += 1
        except Exception as e:
            bad += 1
            print(f"  error en {p}: {e}")
    print(f"etiquetas: {ok} arregladas, {bad} con error")

    moved = 0
    for i, d in enumerate(plan.get("trash", [])):
        p = local(d["path"])
        if os.path.isfile(p):
            to_trash(p, i, d.get("title", ""), d.get("artist", ""))
            moved += 1
    print(f"repetidas a la papelera: {moved}")

    rev = [local(p) for p in plan.get("review", [])]
    write_m3u("/music", "Repetidas para revisar", [p for p in rev if p.startswith("/music/")])
    write_m3u("/otra", "Repetidas para revisar (otra biblioteca)", [p for p in rev if p.startswith("/otra/")])

    out = os.path.join(TRASH, f"revision-{time.strftime('%Y%m%d-%H%M%S')}.json")
    json.dump(log, open(out, "w", encoding="utf-8"), ensure_ascii=False)
    print(f"\nPara deshacer etiquetas: python aplicar.py --deshacer {out}")


def undo(log_file):
    log = json.load(open(log_file, encoding="utf-8"))
    n = 0
    for t in log["tags"]:
        if os.path.isfile(t["path"]):
            write_tags(t["path"], t["old"]["title"], t["old"]["artist"])
            n += 1
    print(f"Deshecho: {n} canciones")


if __name__ == "__main__":
    if sys.argv[1] == "--deshacer":
        undo(sys.argv[2])
    else:
        apply(sys.argv[1])
