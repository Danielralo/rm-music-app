# Instalar la papelera en la laptop (Linux + Docker)

Permite eliminar canciones desde RM Music. Solo funciona para usuarios **admin** de Navidrome.
Lo eliminado va a una carpeta `papelera` y se borra para siempre a los **30 días**.

## 1. Averigua dónde está tu Navidrome
En la laptop:
```bash
docker ps --format '{{.Names}}' | grep -i navidrome
docker inspect navidrome --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}'
docker inspect navidrome --format '{{range .Mounts}}{{.Source}} -> {{.Destination}}{{"\n"}}{{end}}'
```
(Si tu contenedor tiene otro nombre, cámbialo en los comandos.)

- El 2.º comando te dice la **carpeta del docker-compose**. Si sale vacío, Navidrome se creó con `docker run` (ve a la opción B).
- El 3.º te dice qué carpeta es tu **música** (la que va a `/music`) y cuál son los **datos** (la que va a `/data`).

## 2. Copia `papelera.py` a esa carpeta
Desde tu PC (PowerShell), cambiando usuario, nombre de la laptop y carpeta:
```powershell
scp servidor\papelera.py usuario@laptop:/carpeta/del/compose/
```

## 3A. Si usas docker-compose
Abre el `docker-compose.yml` de Navidrome y pega el bloque `papelera:` de
`servidor/docker-compose.yml` debajo de `services:`. Cambia las 2 rutas marcadas con `<<<`
por las que viste en el paso 1. Luego:
```bash
docker compose up -d papelera
docker logs rm-papelera
```
Debe decir: `Papelera lista en el puerto 4534`.

## 3B. Si Navidrome se creó con `docker run`
```bash
docker run -d --name rm-papelera --restart unless-stopped --network host \
  -e NAVIDROME_URL=http://127.0.0.1:4533 \
  -e NAVIDROME_DB=/navidrome-data/navidrome.db \
  -e TZ=America/Mexico_City \
  -v /carpeta/papelera.py:/app/papelera.py:ro \
  -v /ruta/a/tu/musica:/music \
  -v /ruta/a/navidrome/data:/navidrome-data \
  -v /carpeta/papelera:/trash \
  python:3.12-alpine python -u /app/papelera.py
```

## 4. Comprueba
- Si usas firewall (`ufw`): `sudo ufw allow in on tailscale0 to any port 4534`
- En el teléfono: RM Music → Ajustes → **Eliminar canciones** debe decir **Activo**
  (cierra y abre la app si no cambia).

## Recuperar una canción
Está en la carpeta `papelera/<fecha>/Artista/Álbum/...` de la laptop. Muévela de
vuelta a tu carpeta de música y Navidrome la volverá a mostrar en el siguiente escaneo.

> Importante: la ruta de música del servicio debe montarse en `/music`, igual que en
> Navidrome. Si en Navidrome está en otro lugar (p. ej. `/musica`), usa ese mismo
> lugar y pon `MUSIC_DIR` igual.
