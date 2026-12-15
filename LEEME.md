# RM Music

App Android (Flutter) para escuchar tu música de Navidrome a través de Tailscale.

Se ve oscura, en azul eléctrico con neón rosa, y el encabezado muestra fotos propias en paneles que rotan (no vienen en este repo; sin ellas se ve un degradado).

## Pestañas
- **Canciones**: toda tu biblioteca en una sola lista (se guarda en el teléfono, abre al instante). Botón grande **Aleatorio**. Ordenar por nombre, artista, recientes o más reproducidas.
- **Me gusta**: todas las canciones con ♡. Opción "Guardar en el teléfono" para tenerlas siempre sin conexión.
- **Playlists**: crear, renombrar, borrar, quitar canciones, guardar en el teléfono. Incluye "En el teléfono" (lo descargado).
- **Buscar**: por **letra** (escribe la frase que recuerdes, sin importar acentos) y por título/artista.

## Salir
El botón o gesto de atrás en la pantalla principal pregunta "¿Salir de RM Music?" antes de cerrar, igual que RM Movies. Si sales, la música sigue sonando en la notificación.

## Me gusta
Corazón a un toque en: cada canción de cualquier lista, el mini reproductor, la pantalla del reproductor (o doble toque en la portada), la notificación / pantalla de bloqueo y el modo carro.

## Reproductor
- **Transición entre canciones** (crossfade), de 0 a 12 s en Ajustes (6 s por defecto).
- Aleatorio activado por defecto; tocar una canción la reproduce y sigue con el resto al azar.
- Deslizar el mini reproductor o la portada a los lados cambia de canción.
- "Siguientes": ver, quitar (deslizar) o guardar como playlist.
- Botón "Letra".

## Portada de fondo
La portada de lo que suena llena el fondo, difuminada, en todas las pestañas, en la pantalla del reproductor, en el modo carro y en el modo baño. Al cambiar de canción la nueva portada entra con un fundido suave. En el reproductor y el modo carro se mueve muy despacio (se queda quieta si el teléfono tiene activado "Quitar animaciones"). Si la canción no tiene portada, o no hay nada sonando, queda un degradado del tema.

## Modo carro
Icono 🚗 arriba. Botones enormes: anterior / pausa / siguiente, Me gusta y Aleatorio. La hora se ve grande arriba (en horizontal, junto a la canción) y abajo del volumen dice dónde suena la música (el carro, una bocina o "Este teléfono"); un toque ahí deja cambiarlo. La pantalla no se apaga mientras está abierto. Funciona en vertical y horizontal. Los botones del volante/estéreo por Bluetooth también cambian de canción.

## Modo baño
Icono 🛁 arriba (en Canciones, Me gusta y la pantalla del reproductor). La pantalla no se apaga, la hora y la fecha se ven grandes y la música empieza sola (lo que estaba sonando, o toda la biblioteca al azar). Cada botón pide **dos toques**: el primero lo ilumina y dice "Otra vez", el segundo hace la acción (si no tocas de nuevo en 2.5 s se cancela). El gesto de atrás no cierra: para salir, toca **Salir** dos veces. Botones: anterior, pausa, siguiente, bajar y subir volumen, Bocina y Salir.

## Modo sonidero
Desde la pantalla del reproductor. Un botón grande para hablar: la música baja, tu voz sale por la bocina o el carro con eco y al soltar la música regresa. También hay fader de música, botones Callar, Bajar y Regresar, y volumen de voz y eco. Usa el micrófono, así que pide ese permiso la primera vez.

**Botonera** (arriba, al lado de Micrófono): botones con tus propios audios, como en cabina. Tocas uno y suena encima de la música, que baja un poco y regresa al terminar; tocarlo otra vez lo para. Con **Agregar audio** eliges un archivo del teléfono y le pones nombre (se copia a la app, así que funciona aunque borres el original). Mantén presionado un botón para renombrarlo, cambiar el orden o quitarlo. "Música" dice cuánto se oye la música mientras suena el botón. Cada teléfono o PC guarda su propia botonera.

## Cambiar de dispositivo
En la pantalla del reproductor, debajo de los controles, se ve dónde suena la música ("Este teléfono" o el nombre de la bocina Bluetooth). Un toque abre la lista de Android para cambiarlo, la misma del botón de la notificación (Android 14 o más nuevo; en versiones anteriores abre Ajustes de Bluetooth). En el modo baño es el botón **Bocina**.

## Letras
Se piden a Navidrome (archivos `.lrc` junto a la canción o letras dentro del archivo). En Ajustes puedes activar **Buscar letras en internet** (lrclib.net, gratis) para las que falten; se envía el título, artista y álbum. La primera vez, la pestaña Buscar ofrece "Preparar" para descargar las letras de toda la biblioteca.

## Conectarse
- Servidor: `http://<IP-de-Tailscale-de-la-laptop>:4533` (o el nombre MagicDNS).
- Tailscale activo en el teléfono.
- No se guarda la contraseña, sino un token (md5 con sal) como indica la API Subsonic.
- En MIUI: Ajustes → Apps → RM Music → Ahorro de batería → **Sin restricciones**, para que no se corte con la pantalla apagada.

## Compilar
```powershell
flutter build apk --release --split-per-abi --target-platform android-arm64
```
Si la ruta del proyecto es muy larga (límite de 260 caracteres de Windows), compila desde una unidad corta:
```powershell
subst M: (Get-Location).Path; Set-Location M:\
```
(`android/gradle.properties` ya trae `kotlin.incremental=false` para que esto funcione.)

## En la PC (Windows)
La misma app, hecha para usarse con teclado y mouse. No trae modo carro, modo baño, micrófono de sonidero ni el aviso de actualización (en la PC se actualiza compilando otra vez). El menú de pestañas va a la izquierda (Canciones, Me gusta, Playlists, Buscar, Ajustes y, para el admin, Papelera) y el reproductor abajo, con barra de tiempo y volumen propio de la app. Lo que guardas sin conexión y la biblioteca van en AppData, no en Documentos.

En la PC el menú lateral lleva la foto de la tormenta de fondo. La **botonera** se abre con el botón de megáfono del menú o con Ctrl + B; ahí las teclas 1 a 0 tocan los primeros diez botones, Retroceso los calla y el clic derecho da las opciones.

Atajos (F1 los muestra dentro de la app):

| Tecla | Qué hace |
|---|---|
| Espacio | Reproducir o pausar |
| Ctrl + → / Ctrl + ← | Siguiente / anterior |
| Shift + → / Shift + ← | Adelantar / regresar 10 segundos |
| Ctrl + ↑ / Ctrl + ↓ | Subir / bajar volumen |
| Ctrl + M | Silenciar |
| Ctrl + S | Aleatorio, aleatorio DJ o en orden |
| Ctrl + R | Repetir |
| Ctrl + L | Me gusta a lo que suena |
| Ctrl + P | Abrir o cerrar el reproductor grande |
| Ctrl + F | Buscar |
| Ctrl + B | Botonera (1 a 0 tocan los botones, Retroceso los calla) |
| Ctrl + 1 … 6 | Canciones, Me gusta, Playlists, Buscar, Ajustes, Papelera |
| Esc | Regresar |
| Tab y flechas | Moverse por la pantalla |
| Enter | Reproducir la canción o abrir lo enfocado |
| Ctrl + Enter | Mandar la canción a la cola |
| Ctrl + Espacio / Ctrl + clic | Marcar varias canciones |
| Menú o Shift + F10 | Opciones de la canción (también clic derecho) |
| Supr | Eliminar la canción o las marcadas (solo admin; van a la papelera 30 días) |
| F5 | Recargar la biblioteca |
| Teclas multimedia | Reproducir/pausar, siguiente, anterior |

Borrar canciones funciona igual que en el teléfono: solo si tu usuario es admin (lo revisa la papelera de la laptop), siempre con confirmación, y van a la papelera de 30 días que se restaura desde Ajustes → Papelera.

Compilar e instalar (necesita Flutter con soporte de Windows y Visual Studio con "Desarrollo para el escritorio con C++"):
```powershell
.\instalar-pc.ps1
```
Revisa el código, compila, copia la app a `%LOCALAPPDATA%\Programs\RM Music` y deja el acceso en el menú Inicio. Para actualizarla se corre otra vez con la app cerrada. La PC necesita Tailscale para llegar a la laptop.

## Código
- `lib/api/` cliente Subsonic y modelos
- `lib/state/` sesión y me gusta, biblioteca, letras, descargas, reproductor con crossfade (`just_audio` ×2 + `audio_service`)
- `lib/ui/` pantallas, reproductor y modo carro; `lib/ui/desktop.dart` es la versión de PC (menú, reproductor de abajo y atajos)
- `lib/platform.dart` dice si corre en la PC y dónde guardar los datos
