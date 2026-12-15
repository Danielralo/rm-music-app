"""Lee las etiquetas de toda la música y las imprime como JSON (una por línea).
No cambia nada.

  python etiquetas.py /srv/datos/musica /srv/datos/otra-biblioteca > etiquetas.jsonl
"""
import json
import os
import sys

import mutagen

AUDIO = (".mp3", ".flac", ".m4a", ".ogg", ".opus", ".wma", ".aac", ".wav")
EASY = ("title", "artist", "album", "albumartist", "tracknumber", "date", "genre")
ASF = {"title": "Title", "artist": "Author", "album": "WM/AlbumTitle",
       "albumartist": "WM/AlbumArtist", "tracknumber": "WM/TrackNumber",
       "date": "WM/Year", "genre": "WM/Genre"}


def first(v):
    if v is None:
        return ""
    if isinstance(v, (list, tuple)):
        v = v[0] if v else ""
    return str(v).strip()


def read(path):
    out = {"path": path}
    try:
        f = mutagen.File(path, easy=not path.lower().endswith(".wma"))
    except Exception as e:
        out["error"] = str(e)
        return out
    if f is None:
        out["error"] = "formato no reconocido"
        return out
    out["secs"] = round(getattr(f.info, "length", 0) or 0)
    tags = f.tags or {}
    if path.lower().endswith(".wma"):
        for k, native in ASF.items():
            out[k] = first(tags.get(native))
    else:
        for k in EASY:
            try:
                out[k] = first(tags.get(k))
            except Exception:
                out[k] = ""
    # ¿tiene portada?
    try:
        raw = mutagen.File(path)
        t = raw.tags or {}
        keys = list(t.keys()) if hasattr(t, "keys") else []
        out["cover"] = any(str(k).startswith(("APIC", "covr", "metadata_block_picture", "WM/Picture"))
                           for k in keys) or bool(getattr(raw, "pictures", None))
    except Exception:
        out["cover"] = False
    return out


def main():
    for root in sys.argv[1:]:
        for d, _, files in os.walk(root):
            for name in sorted(files):
                if name.lower().endswith(AUDIO):
                    rec = read(os.path.join(d, name))
                    print(json.dumps(rec, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
