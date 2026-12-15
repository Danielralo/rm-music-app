import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;
import 'package:provider/provider.dart';

import '../state/library.dart';
import '../state/player.dart';
import '../state/session.dart';
import 'backdrop.dart';
import 'botonera.dart';
import 'pages.dart';
import 'look.dart';
import 'player_ui.dart';
import 'widgets.dart';

// =====================================================================
// RM Music en la PC: menú a la izquierda, reproductor abajo y todo se
// maneja con el teclado. Sin modo carro, modo baño ni sonidero.
// =====================================================================

/// Navegador principal de la app (para los atajos que abren pantallas).
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Sabe si arriba hay un diálogo o un menú abierto.
final desktopRoutes = _TopRouteObserver();

final _shellKey = GlobalKey<_DesktopShellState>();

class _TopRouteObserver extends NavigatorObserver {
  final List<Route<dynamic>> _stack = [];
  bool get popupOnTop => _stack.isNotEmpty && _stack.last is PopupRoute;
  bool get nowPlayingOpen => _stack.any((r) => r.settings.name == nowPlayingRouteName);
  bool get botoneraOnTop => _stack.isNotEmpty && _stack.last.settings.name == botoneraRouteName;

  @override
  void didPush(Route route, Route? previousRoute) => _stack.add(route);
  @override
  void didPop(Route route, Route? previousRoute) => _stack.remove(route);
  @override
  void didRemove(Route route, Route? previousRoute) => _stack.remove(route);
  @override
  void didReplace({Route? newRoute, Route? oldRoute}) {
    final i = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (i >= 0 && newRoute != null) {
      _stack[i] = newRoute;
    } else if (newRoute != null) {
      _stack.add(newRoute);
    }
  }
}

/// Una pestaña del menú de la izquierda.
class _Tab {
  final String label;
  final IconData icon, selected;
  final Widget page;
  final bool adminOnly;
  const _Tab(this.label, this.icon, this.selected, this.page, {this.adminOnly = false});
}

const _tabs = [
  _Tab('Canciones', Icons.music_note_outlined, Icons.music_note, SongsPage()),
  _Tab('Me gusta', Icons.favorite_border, Icons.favorite, LikesPage()),
  _Tab('Playlists', Icons.queue_music_outlined, Icons.queue_music, PlaylistsPage()),
  _Tab('Buscar', Icons.search, Icons.search, SearchPage()),
  _Tab('Ajustes', Icons.settings_outlined, Icons.settings, SettingsPage()),
  // solo el admin ve la papelera (el servidor también lo revisa)
  _Tab('Papelera', Icons.delete_outline, Icons.delete, TrashPage(), adminOnly: true),
];

const _searchTab = 3;

class DesktopShell extends StatefulWidget {
  DesktopShell() : super(key: _shellKey);
  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  int _tab = 0;
  final _navKeys = List.generate(_tabs.length, (_) => GlobalKey<NavigatorState>());
  // los menús ⋮ se abren dentro de cada pestaña: hay que saber si hay uno abierto
  final _observers = List.generate(_tabs.length, (_) => _TopRouteObserver());
  bool get popupOnTop => _observers[_tab].popupOnTop;

  List<int> _visible(bool admin) => [
        for (var i = 0; i < _tabs.length; i++)
          if (!_tabs[i].adminOnly || admin) i,
      ];

  void select(int i) {
    if (i < 0 || i >= _tabs.length) return;
    if (_tabs[i].adminOnly && !context.read<Session>().canDelete) return;
    if (i == _tab) {
      // tocar de nuevo la pestaña vuelve a su inicio
      _navKeys[i].currentState?.popUntil((r) => r.isFirst);
    } else {
      setState(() => _tab = i);
    }
  }

  /// Ctrl+1…6: la pestaña según su lugar en el menú.
  void selectByPosition(int n) {
    final visible = _visible(context.read<Session>().canDelete);
    if (n >= 0 && n < visible.length) select(visible[n]);
  }

  void focusSearch() {
    if (_tab != _searchTab) setState(() => _tab = _searchTab);
    _navKeys[_searchTab].currentState?.popUntil((r) => r.isFirst);
    WidgetsBinding.instance.addPostFrameCallback((_) => searchFocus.requestFocus());
  }

  /// Esc: regresa una pantalla dentro de la pestaña (o cancela la selección).
  Future<void> back() async {
    final nav = _navKeys[_tab].currentState;
    if (nav != null && await nav.maybePop()) return;
    // si el foco estaba en el cuadro de búsqueda, lo suelta para usar las flechas
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.select<Session, bool>((s) => s.canDelete);
    final visible = _visible(admin);
    if (!visible.contains(_tab)) _tab = 0;
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: Column(children: [
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PcSideBackground(child: NavigationRail(
              extended: wide,
              minExtendedWidth: 200,
              backgroundColor: Colors.transparent,
              indicatorColor: scheme.secondaryContainer,
              labelType: wide ? NavigationRailLabelType.none : NavigationRailLabelType.all,
              selectedIndex: visible.indexOf(_tab),
              onDestinationSelected: (i) => select(visible[i]),
              leading: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: wide
                    ? Text('RM MUSIC',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w900,
                            fontStyle: FontStyle.italic,
                            letterSpacing: 1.5,
                            color: Colors.white,
                            shadows: neonGlow()))
                    : Icon(Icons.graphic_eq_rounded, color: scheme.primary, size: 30, shadows: neonGlow()),
              ),
              trailing: Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        tooltip: 'Botonera (Ctrl+B)',
                        icon: const Icon(Icons.campaign_outlined),
                        onPressed: () => openBotonera(context),
                      ),
                      IconButton(
                        tooltip: 'Atajos de teclado (F1)',
                        icon: const Icon(Icons.keyboard_outlined),
                        onPressed: () => showShortcutsHelp(context),
                      ),
                    ]),
                  ),
                ),
              ),
              destinations: [
                for (final i in visible)
                  NavigationRailDestination(
                    icon: Icon(_tabs[i].icon),
                    selectedIcon: Icon(_tabs[i].selected),
                    label: Text(_tabs[i].label),
                  ),
              ],
            )),
            Expanded(
              // la portada de lo que suena de fondo, igual que en el teléfono
              child: CoverBackdropScope(
                child: IndexedStack(
                  index: _tab,
                  children: [
                    for (var i = 0; i < _tabs.length; i++)
                      // solo la pestaña visible recibe el foco del teclado
                      ExcludeFocus(
                        excluding: i != _tab,
                        child: Navigator(
                          key: _navKeys[i],
                          observers: [_observers[i]],
                          onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => _tabs[i].page),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ]),
        ),
        const DesktopPlayerBar(),
      ]),
    );
  }
}

// =====================================================================
// ATAJOS DE TECLADO (en toda la app, también en el reproductor grande)
// =====================================================================

/// Envuelve toda la app en la PC (va en MaterialApp.builder, arriba del
/// navegador), así los atajos funcionan en cualquier pantalla.
class DesktopKeys extends StatelessWidget {
  final Widget child;
  const DesktopKeys({super.key, required this.child});

  static bool _inTextField() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText || ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _onKey(BuildContext context, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final hw = HardwareKeyboard.instance;
    final ctrl = hw.isControlPressed;
    final shift = hw.isShiftPressed;
    final alt = hw.isAltPressed;
    final typing = _inTextField();
    final popup = desktopRoutes.popupOnTop || (_shellKey.currentState?.popupOnTop ?? false);
    final player = context.read<Player>();
    final repeat = e is KeyRepeatEvent;

    KeyEventResult done(void Function() f) {
      f();
      return KeyEventResult.handled;
    }

    // --- teclas multimedia del teclado: siempre ---
    if (!repeat) {
      if (k == LogicalKeyboardKey.mediaPlayPause || k == LogicalKeyboardKey.mediaPlay ||
          k == LogicalKeyboardKey.mediaPause) {
        return done(player.togglePlay);
      }
      if (k == LogicalKeyboardKey.mediaTrackNext) return done(player.next);
      if (k == LogicalKeyboardKey.mediaTrackPrevious) return done(player.previous);
      if (k == LogicalKeyboardKey.mediaStop) return done(player.pause);
    }

    // con un diálogo o menú abierto, las teclas son de él (Enter, Esc, flechas…)
    if (popup || alt) return KeyEventResult.ignored;

    if (!ctrl && !shift) {
      if (repeat) {
        // dejar presionado Espacio no debe pausar y reanudar sin parar
        return k == LogicalKeyboardKey.space && !typing ? KeyEventResult.handled : KeyEventResult.ignored;
      }
      if (k == LogicalKeyboardKey.f1) return done(_help);
      if (k == LogicalKeyboardKey.escape) return done(_back);
      // escribiendo, el espacio y F5 son del texto
      if (typing) return KeyEventResult.ignored;
      if (k == LogicalKeyboardKey.space) return done(player.togglePlay);
      if (k == LogicalKeyboardKey.f5) return done(() => context.read<Library>().refresh());
      return KeyEventResult.ignored;
    }

    // flechas con Shift o Ctrl: en un cuadro de texto mueven el cursor
    final arrows = k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight ||
        k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown;
    if (arrows && typing) return KeyEventResult.ignored;

    if (shift && !ctrl) {
      if (k == LogicalKeyboardKey.arrowRight) return done(() => _seekBy(player, 10));
      if (k == LogicalKeyboardKey.arrowLeft) return done(() => _seekBy(player, -10));
      return KeyEventResult.ignored;
    }
    if (!ctrl || shift) return KeyEventResult.ignored;

    // --- con Ctrl ---
    if (k == LogicalKeyboardKey.arrowRight) return repeat ? KeyEventResult.handled : done(player.next);
    if (k == LogicalKeyboardKey.arrowLeft) return repeat ? KeyEventResult.handled : done(player.previous);
    if (k == LogicalKeyboardKey.arrowUp) return done(() => player.setAppVolume(player.volume + 0.05));
    if (k == LogicalKeyboardKey.arrowDown) return done(() => player.setAppVolume(player.volume - 0.05));
    if (repeat) return KeyEventResult.ignored;
    if (k == LogicalKeyboardKey.keyF) return done(_search);
    if (k == LogicalKeyboardKey.keyM) return done(() => _toggleMute(player));
    if (k == LogicalKeyboardKey.keyS) return done(() => _cycleMode(context, player));
    if (k == LogicalKeyboardKey.keyR) return done(player.cycleLoop);
    if (k == LogicalKeyboardKey.keyL) return done(() => _likeCurrent(context, player));
    if (k == LogicalKeyboardKey.keyP) return done(() => _toggleNowPlaying(player));
    if (k == LogicalKeyboardKey.keyB) return done(_toggleBotonera);
    if (k == LogicalKeyboardKey.comma) return done(() => _goTab(4));
    if (k == LogicalKeyboardKey.slash) return done(_help);
    const digits = [
      LogicalKeyboardKey.digit1, LogicalKeyboardKey.digit2, LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4, LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit6,
    ];
    final n = digits.indexOf(k);
    if (n >= 0) return done(() => _goPosition(n));
    return KeyEventResult.ignored;
  }

  // ---- acciones ----
  static NavigatorState? get _root => rootNavigatorKey.currentState;

  /// Cierra lo que esté encima de las pestañas (reproductor grande).
  static void _closeOverlays() => _root?.popUntil((r) => r.isFirst);

  void _goTab(int i) {
    _closeOverlays();
    _shellKey.currentState?.select(i);
  }

  void _goPosition(int n) {
    _closeOverlays();
    _shellKey.currentState?.selectByPosition(n);
  }

  void _search() {
    _closeOverlays();
    _shellKey.currentState?.focusSearch();
  }

  Future<void> _back() async {
    final root = _root;
    if (root != null && root.canPop()) {
      await root.maybePop(); // cierra el reproductor grande o la letra
      return;
    }
    await _shellKey.currentState?.back();
  }

  void _help() {
    final ctx = _root?.overlay?.context;
    if (ctx != null) showShortcutsHelp(ctx);
  }

  void _seekBy(Player p, int seconds) {
    if (p.current == null) return;
    var to = p.position + Duration(seconds: seconds);
    if (to < Duration.zero) to = Duration.zero;
    if (p.duration > Duration.zero && to > p.duration) to = p.duration - const Duration(seconds: 1);
    p.seek(to);
  }

  static double _beforeMute = 1;
  void _toggleMute(Player p) {
    if (p.volume > 0) {
      _beforeMute = p.volume;
      p.setAppVolume(0);
    } else {
      p.setAppVolume(_beforeMute > 0 ? _beforeMute : 1);
    }
  }

  void _toast(BuildContext context, String msg) {
    final ctx = _root?.overlay?.context;
    if (ctx != null) showMsg(ctx, msg);
  }

  Future<void> _cycleMode(BuildContext context, Player p) async {
    await p.cycleMode();
    if (context.mounted) _toast(context, p.mode.label);
  }

  Future<void> _likeCurrent(BuildContext context, Player p) async {
    final s = p.current;
    if (s == null) return;
    try {
      await p.toggleLikeCurrent();
      if (context.mounted) {
        final liked = context.read<Session>().isLiked(s.id);
        _toast(context, liked ? '♥ "${s.title}" en Me gusta' : 'Quitada de Me gusta');
      }
    } catch (e) {
      if (context.mounted) _toast(context, '$e');
    }
  }

  void _toggleBotonera() {
    if (desktopRoutes.botoneraOnTop) {
      _root?.pop();
    } else {
      final ctx = _root?.overlay?.context;
      if (ctx != null) openBotonera(ctx);
    }
  }

  void _toggleNowPlaying(Player p) {
    if (desktopRoutes.nowPlayingOpen) {
      _closeOverlays();
    } else if (p.current != null) {
      final ctx = _root?.overlay?.context;
      if (ctx != null) openNowPlaying(ctx);
    }
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false, // solo escucha; el foco lo tienen las pantallas
        onKeyEvent: (_, e) => _onKey(context, e),
        child: child,
      );
}

/// La lista de atajos (F1 o Ctrl+/).
const shortcutsHelp = <(String, String)>[
  ('Espacio', 'Reproducir o pausar'),
  ('Ctrl + → / Ctrl + ←', 'Siguiente / anterior'),
  ('Shift + → / Shift + ←', 'Adelantar / regresar 10 segundos'),
  ('Ctrl + ↑ / Ctrl + ↓', 'Subir / bajar volumen'),
  ('Ctrl + M', 'Silenciar'),
  ('Ctrl + S', 'Aleatorio, aleatorio DJ o en orden'),
  ('Ctrl + R', 'Repetir'),
  ('Ctrl + L', 'Me gusta a lo que suena'),
  ('Ctrl + P', 'Abrir o cerrar el reproductor grande'),
  ('Ctrl + F', 'Buscar'),
  ('Ctrl + B', 'Botonera (ahí, 1 a 0 tocan los botones y Retroceso los calla)'),
  ('Ctrl + 1 … 6', 'Canciones, Me gusta, Playlists, Buscar, Ajustes, Papelera'),
  ('Esc', 'Regresar'),
  ('Tab y flechas', 'Moverse por la pantalla'),
  ('Enter', 'Reproducir la canción o abrir lo que está enfocado'),
  ('Ctrl + Enter', 'Mandar la canción a la cola'),
  ('Ctrl + Espacio / Ctrl + clic', 'Marcar varias canciones'),
  ('Menú o Shift + F10', 'Opciones de la canción (también clic derecho)'),
  ('Supr', 'Eliminar la canción (solo admin; va a la papelera 30 días)'),
  ('F5', 'Recargar la biblioteca'),
  ('F1 o Ctrl + /', 'Ver estos atajos'),
];

Future<void> showShortcutsHelp(BuildContext context) => showDialog<void>(
      context: context,
      builder: (ctx) {
        final t = Theme.of(ctx).textTheme;
        final scheme = Theme.of(ctx).colorScheme;
        return AlertDialog(
          icon: const Icon(Icons.keyboard_outlined, size: 32),
          title: const Text('Atajos de teclado'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Table(
                columnWidths: const {0: IntrinsicColumnWidth(), 1: FlexColumnWidth()},
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                children: [
                  for (final (keys, what) in shortcutsHelp)
                    TableRow(children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 5, 20, 5),
                        child: Text(keys,
                            style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: scheme.primary)),
                      ),
                      Text(what, style: t.bodyMedium),
                    ]),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(autofocus: true, onPressed: () => Navigator.pop(ctx), child: const Text('Listo')),
          ],
        );
      },
    );

// =====================================================================
// REPRODUCTOR DE ABAJO
// =====================================================================
class DesktopPlayerBar extends StatelessWidget {
  const DesktopPlayerBar({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<Player>();
    final song = player.current;
    final scheme = Theme.of(context).colorScheme;
    if (song == null) return const SizedBox.shrink();
    return Material(
      color: scheme.surfaceContainerLow,
      // orilla de neón arriba, de azul a rosa, con brillo
      shape: const Border(top: BorderSide(color: neonBlue, width: 1.5)),
      elevation: 12,
      shadowColor: neonBlue,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 92,
          child: Row(children: [
            // izquierda: la canción (clic = reproductor grande)
            Expanded(
              flex: 3,
              child: Row(children: [
                const SizedBox(width: 12),
                Tooltip(
                  message: 'Abrir el reproductor (Ctrl+P)',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => openNowPlaying(context),
                    child: Cover(song.coverArt, size: 60),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
                    Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ]),
                ),
                LikeButton(song: song),
              ]),
            ),
            // centro: controles y barra de tiempo
            Expanded(
              flex: 4,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(
                    tooltip: '${player.mode.label} (Ctrl+S)',
                    icon: Icon(modeIcon(player.mode), color: player.mode == PlayMode.ordered ? null : scheme.primary),
                    onPressed: player.cycleMode,
                  ),
                  IconButton(
                    tooltip: 'Anterior (Ctrl+←)',
                    iconSize: 30,
                    icon: const Icon(Icons.skip_previous_rounded),
                    onPressed: player.previous,
                  ),
                  Tooltip(message: 'Reproducir o pausar (Espacio)', child: const PlayPauseButton(size: 30, compact: true)),
                  IconButton(
                    tooltip: 'Siguiente (Ctrl+→)',
                    iconSize: 30,
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: player.next,
                  ),
                  IconButton(
                    tooltip: 'Repetir (Ctrl+R)',
                    icon: Icon(
                      player.loopMode == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                      color: player.loopMode == LoopMode.off ? null : scheme.primary,
                    ),
                    onPressed: player.cycleLoop,
                  ),
                ]),
                _DesktopSeek(player: player),
              ]),
            ),
            // derecha: letra, cola y volumen
            Expanded(
              flex: 3,
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                IconButton(
                  tooltip: 'Letra',
                  icon: const Icon(Icons.lyrics_outlined),
                  onPressed: () => showLyrics(context, song),
                ),
                IconButton(
                  tooltip: 'Reproductor grande y siguientes (Ctrl+P)',
                  icon: const Icon(Icons.open_in_full_rounded),
                  onPressed: () => openNowPlaying(context),
                ),
                const _VolumeControl(),
                const SizedBox(width: 12),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

String _fmt(Duration d) {
  final m = d.inMinutes;
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// Barra de tiempo: se puede arrastrar o mover con las flechas cuando tiene foco.
class _DesktopSeek extends StatefulWidget {
  final Player player;
  const _DesktopSeek({required this.player});
  @override
  State<_DesktopSeek> createState() => _DesktopSeekState();
}

class _DesktopSeekState extends State<_DesktopSeek> {
  double? _drag; // milisegundos mientras se arrastra

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    final style = Theme.of(context).textTheme.labelSmall;
    return StreamBuilder<Duration>(
      stream: p.positionStream,
      builder: (context, snap) {
        final dur = p.duration.inMilliseconds.toDouble();
        final pos = (_drag ?? (snap.data ?? p.position).inMilliseconds.toDouble()).clamp(0.0, dur > 0 ? dur : 1.0);
        return Row(children: [
          SizedBox(width: 44, child: Text(_fmt(Duration(milliseconds: pos.round())), textAlign: TextAlign.right, style: style)),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                value: pos,
                max: dur > 0 ? dur : 1,
                onChanged: dur > 0 ? (v) => setState(() => _drag = v) : null,
                onChangeEnd: (v) {
                  p.seek(Duration(milliseconds: v.round()));
                  setState(() => _drag = null);
                },
              ),
            ),
          ),
          SizedBox(width: 44, child: Text(_fmt(p.duration), style: style)),
        ]);
      },
    );
  }
}

/// Volumen de la app (Ctrl+↑ / Ctrl+↓, Ctrl+M para silenciar).
class _VolumeControl extends StatelessWidget {
  const _VolumeControl();

  @override
  Widget build(BuildContext context) {
    final player = context.watch<Player>();
    final v = player.volume;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
        tooltip: v == 0 ? 'Quitar silencio (Ctrl+M)' : 'Silenciar (Ctrl+M)',
        icon: Icon(v == 0
            ? Icons.volume_off_rounded
            : v < 0.5
                ? Icons.volume_down_rounded
                : Icons.volume_up_rounded),
        onPressed: () => player.setAppVolume(v == 0 ? 1 : 0),
      ),
      SizedBox(
        width: 120,
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
          ),
          child: Slider(
            value: v,
            onChanged: player.setAppVolume,
            semanticFormatterCallback: (x) => '${(x * 100).round()} %',
          ),
        ),
      ),
    ]);
  }
}
