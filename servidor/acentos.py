"""Arregla acentos mal codificados en la música: nombres de carpetas/archivos
y etiquetas (título, artista, álbum).

  python acentos.py /srv/datos/musica /srv/datos/otra-biblioteca          -> solo muestra
  python acentos.py --aplicar /srv/datos/musica /srv/datos/otra-biblioteca -> cambia
  python acentos.py --deshacer /srv/datos/acentos-XXXX.json       -> regresa todo

Casos que arregla:
  * "ObsesiÃ³n"  (UTF-8 leído como Latin-1)              -> "Obsesión"
  * bytes Latin-1 sueltos que no son UTF-8 válido           -> "OBSESIÓN"
Si no se puede saber qué letra era, no lo toca (lo reporta).
"""
import json
import os
import sys
import time

MARKERS = ("Ã", "Â", "â€", "Ä", "Å")
TAGS = ("title", "artist", "album", "albumartist")


def fix_text(s):
    """Devuelve el texto arreglado, o None si no hay nada que arreglar."""
    if not isinstance(s, str) or not s:
        return None
    # 1) bytes inválidos (os.listdir los da como \udcXX): eran Latin-1
    if any("\udc80" <= c <= "\udcff" for c in s):
        raw = s.encode("utf-8", "surrogateescape")
        try:
            return raw.decode("utf-8")
        except UnicodeDecodeError:
            return raw.decode("cp1252", "replace") if b"\x81" not in raw else raw.decode("latin-1")
    # 2) mojibake: UTF-8 que alguien leyó como Latin-1/cp1252 (una o dos veces)
    if any(m in s for m in MARKERS):
        cur = s
        for _ in range(2):
            fixed = None
            for enc in ("cp1252", "latin-1"):
                try:
                    fixed = cur.encode(enc).decode("utf-8")
                    break
                except (UnicodeEncodeError, UnicodeDecodeError):
                    continue
            if fixed is None or fixed == cur:
                break
            cur = fixed
            if not any(m in cur for m in MARKERS):
                break
        if cur != s and sum(cur.count(m) for m in MARKERS) < sum(s.count(m) for m in MARKERS):
            return cur
    return None


def suspicious(s):
    return "�" in s or any(m in s for m in MARKERS)


def show(s):
    return s.encode("utf-8", "backslashreplace").decode("utf-8")


def scan(roots, apply):
    try:
        import mutagen  # etiquetas
    except ImportError:
        mutagen = None
        print("(mutagen no está instalado: solo reviso nombres de archivo)\n")

    log = {"renames": [], "tags": []}
    unknown = []
    n_files = 0
    for root in roots:
        # de lo más profundo hacia arriba, para no romper rutas al renombrar
        for d, dirs, files in os.walk(root, topdown=False):
            for name in files:
                n_files += 1
                path = os.path.join(d, name)
                if mutagen and name.lower().endswith((".mp3", ".flac", ".m4a", ".ogg", ".opus")):
                    try:
                        fix_tags(mutagen, path, apply, log, unknown)
                    except Exception as e:
                        print(f"  ERROR leyendo etiquetas de {show(path)}: {e}")
            for name in files + dirs:
                new = fix_text(name)
                if new is None:
                    if suspicious(name):
                        unknown.append(os.path.join(d, name))
                    continue
                old_p, new_p = os.path.join(d, name), os.path.join(d, new)
                if os.path.exists(new_p):
                    print(f"  OMITIDO (ya existe) {show(old_p)}")
                    continue
                print(f"  NOMBRE  {show(name)}\n       -> {new}   ({show(d)})")
                if apply:
                    os.rename(old_p, new_p)
                    log["renames"].append({"old": os.fsencode(old_p).hex(), "new": new_p})
    return log, unknown, n_files


def fix_tags(mutagen, path, apply, log, unknown):
    try:
        f = mutagen.File(path, easy=True)
    except Exception:
        return
    if not f or not f.tags:
        return
    changed = {}
    for k in TAGS:
        try:
            vals = f.tags.get(k)
        except Exception:
            continue
        if not vals:
            continue
        if isinstance(vals, str):
            vals = [vals]
        vals = [v for v in vals if isinstance(v, str)]
        if not vals:
            continue
        new_vals = [fix_text(v) or v for v in vals]
        if new_vals != list(vals):
            changed[k] = (list(vals), new_vals)
        elif any(suspicious(v) for v in vals):
            unknown.append(f"{path}  [{k}: {vals[0]}]")
    if not changed:
        return
    for k, (old, new) in changed.items():
        print(f"  ETIQUETA {k}: {old[0]}\n        -> {new[0]}   ({show(os.path.basename(path))})")
    if apply:
        for k, (_, new) in changed.items():
            f.tags[k] = new
        f.save()
        log["tags"].append({"path": path, "old": {k: o for k, (o, _) in changed.items()}})


def undo(logfile):
    import mutagen
    log = json.load(open(logfile, encoding="utf-8"))
    for t in log["tags"]:
        p = t["path"]
        # la ruta pudo cambiar después; se deshacen etiquetas antes que nombres
        if os.path.exists(p):
            f = mutagen.File(p, easy=True)
            for k, v in t["old"].items():
                f.tags[k] = v
            f.save()
    for r in reversed(log["renames"]):
        os.rename(r["new"], bytes.fromhex(r["old"]))
    print(f"Deshecho: {len(log['renames'])} nombres, {len(log['tags'])} archivos de etiquetas")


def main():
    args = sys.argv[1:]
    if args and args[0] == "--deshacer":
        return undo(args[1])
    apply = bool(args) and args[0] == "--aplicar"
    roots = [a for a in args if not a.startswith("--")]
    print("APLICANDO CAMBIOS\n" if apply else "SIMULACIÓN: no se cambia nada\n")
    log, unknown, n = scan(roots, apply)
    print(f"\nRevisados {n} archivos.")
    print(f"Nombres a arreglar: {len(log['renames']) if apply else 'ver arriba'}")
    if unknown:
        print(f"\nNo se puede saber qué letra era ({len(unknown)}), se dejan igual:")
        for u in unknown[:80]:
            print("  ?", show(u))
    if apply and (log["renames"] or log["tags"]):
        out = os.path.join(os.path.dirname(roots[0].rstrip("/")), f"acentos-{time.strftime('%Y%m%d-%H%M%S')}.json")
        json.dump(log, open(out, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
        print(f"\nPara deshacer: python acentos.py --deshacer {out}")


if __name__ == "__main__":
    main()
