# RM Music

App de música propia, hecha en **Flutter**, para escuchar desde el teléfono (Android) y la PC (Windows) la biblioteca que vive en mi servidor casero con **Navidrome**, conectada de forma privada por **Tailscale**.

> Proyecto personal desarrollado con **IA como compañera de programación** (Claude Code). Yo definí qué necesitaba la app, probé cada versión en mis dispositivos, revisé los cambios y los publiqué; la IA me ayudó a diseñar, escribir y depurar el código.

## Lo que hace
- Biblioteca completa sin conexión, Me gusta, playlists, búsqueda por letra y por título/artista.
- Reproductor con crossfade, cola editable, letras sincronizadas (Navidrome o lrclib.net).
- **Modo carro** (botones enormes, hora y salida de audio a la vista) y **modo baño** (pantalla siempre encendida, cada botón pide dos toques para evitar toques accidentales).
- **Modo sonidero**: micrófono con eco encima de la música y una botonera de audios propios.
- Controles en la notificación, cambio de bocina Bluetooth, widget de Android para prender/apagar Tailscale.
- Varias bibliotecas (una por persona de la familia) y actualización de la app desde el propio servidor.
- Versión de escritorio para Windows con el mismo look.

Detalle de cada función en [LEEME.md](LEEME.md).

## Tecnología
| Parte | Herramientas |
|---|---|
| App | Flutter / Dart, `just_audio`, `audio_service`, `provider`, `shared_preferences` |
| Android nativo | Kotlin (widget de pantalla de inicio) |
| Servidor | Navidrome (API Subsonic) en Docker, servicio de apoyo en Python (papelera, actualizaciones, escuchar juntos) |
| Scripts | Python para limpiar etiquetas y acentos, detectar repetidas y armar playlists; PowerShell para compilar y publicar |
| Red | Tailscale (sin abrir puertos a internet) |

## Estructura
```
lib/        app Flutter (api, estado, pantallas)
android/    proyecto Android (incluye el widget de Tailscale)
windows/    proyecto de escritorio
servidor/   servicio Python + docker-compose y scripts de mantenimiento de la biblioteca
```

## Compilar
```bash
flutter pub get
flutter build apk --release      # Android
flutter build windows --release  # Windows
```
En la app se escribe la dirección del servidor Navidrome (`http://<servidor>:4533`), el usuario y la contraseña. La contraseña no se guarda: se guarda un token con sal, como pide la API Subsonic.

## Notas
- Este repositorio es una copia pública y limpia: no trae contraseñas, direcciones de mi red, música, playlists ni fotos. Los íconos son genéricos.
- Las fotos del encabezado van en `assets/pc/` (ver el LEEME de esa carpeta).
