import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../state/library.dart';
import '../state/player.dart';
import '../platform.dart';
import '../state/system.dart';
import 'backdrop.dart';
import 'widgets.dart';

void openBathMode(BuildContext context) {
  if (BathModePage.isOpen) return;
  Navigator.of(context, rootNavigator: true)
      .push(MaterialPageRoute(builder: (_) => const BathModePage(), fullscreenDialog: true));
}

/// Botón para entrar al modo baño (barra de arriba).
Widget bathButton(BuildContext context) => isDesktop
    ? const SizedBox.shrink() // en la PC no hay modo baño
    : IconButton(
        tooltip: 'Modo baño',
        icon: const Icon(Icons.bathtub_outlined),
        onPressed: () => openBathMode(context),
      );

// =====================================================================
// MODO BAÑO: la pantalla no se apaga, la hora se ve enorme y cada botón
// pide dos toques (con las manos mojadas es fácil tocar sin querer).
// =====================================================================
class BathModePage extends StatefulWidget {
  const BathModePage({super.key});

  static bool isOpen = false;

  @override
  State<BathModePage> createState() => _BathModePageState();
}

class _BathModePageState extends State<BathModePage> {
  /// Cuánto espera el segundo toque antes de olvidar el primero.
  static const _confirmWindow = Duration(milliseconds: 2500);

  DateTime _now = DateTime.now();
  Timer? _clock;
  String? _armed; // botón que ya recibió el primer toque
  Timer? _armTimer;
  Volume? _vol;
  String? _msg;
  Timer? _msgTimer;

  @override
  void initState() {
    super.initState();
    BathModePage.isOpen = true;
    WakelockPlus.enable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      final n = DateTime.now();
      if (n.minute != _now.minute || n.hour != _now.hour) setState(() => _now = n);
    });
    _refreshVol();
    // que suene música al entrar: lo que ya estaba o toda la biblioteca al azar
    WidgetsBinding.instance.addPostFrameCallback((_) => _startMusic());
  }

  void _startMusic() {
    if (!mounted) return;
    final player = context.read<Player>();
    if (player.hasQueue) {
      if (!player.playing) player.play();
      return;
    }
    final songs = context.read<Library>().songs;
    if (songs.isNotEmpty) player.playSongs(songs, mode: PlayMode.shuffle);
  }

  @override
  void dispose() {
    BathModePage.isOpen = false;
    _clock?.cancel();
    _armTimer?.cancel();
    _msgTimer?.cancel();
    WakelockPlus.disable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _refreshVol() async {
    try {
      final v = await SystemBridge.getVolume();
      if (mounted) setState(() => _vol = v);
    } catch (_) {}
  }

  Future<void> _changeVol(int steps) async {
    try {
      final v = await SystemBridge.changeVolume(steps);
      if (mounted) setState(() => _vol = v);
    } catch (_) {}
  }

  void _show(String text) {
    _msgTimer?.cancel();
    setState(() => _msg = text);
    _msgTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _msg = null);
    });
  }

  /// Primer toque: el botón se ilumina y dice "Otra vez". Segundo toque
  /// (antes de 2.5 s): se hace la acción.
  void _tap(String id, VoidCallback action) {
    if (_armed == id) {
      _armTimer?.cancel();
      setState(() => _armed = null);
      HapticFeedback.heavyImpact();
      action();
      return;
    }
    HapticFeedback.selectionClick();
    _armTimer?.cancel();
    setState(() => _armed = id);
    _armTimer = Timer(_confirmWindow, () {
      if (mounted) setState(() => _armed = null);
    });
  }

  Future<void> _output() async {
    final r = await SystemBridge.openOutputSwitcher();
    if (!mounted) return;
    if (r == 'bluetooth') _show('Elige la bocina en Bluetooth');
    if (r == 'error') _show('No se pudo abrir la lista de dispositivos');
  }

  static const _days = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
  static const _months = [
    'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
    'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
  ];

  @override
  Widget build(BuildContext context) {
    final player = context.watch<Player>();
    final song = player.current;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final h24 = MediaQuery.alwaysUse24HourFormatOf(context);
    final hour = h24 ? _now.hour : (_now.hour % 12 == 0 ? 12 : _now.hour % 12);
    final time = '${h24 ? hour.toString().padLeft(2, '0') : hour}:${_now.minute.toString().padLeft(2, '0')}';
    final ampm = h24 ? null : (_now.hour < 12 ? 'a. m.' : 'p. m.');
    final date = '${_days[_now.weekday - 1]} ${_now.day} de ${_months[_now.month - 1]}';

    Widget big(String id, IconData icon, String label, VoidCallback onConfirm,
        {bool primary = false, double size = 64}) {
      final armed = _armed == id;
      final bg = armed
          ? scheme.tertiary
          : primary
              ? scheme.primaryContainer
              : scheme.surfaceContainerHigh;
      final fg = armed
          ? scheme.onTertiary
          : primary
              ? scheme.onPrimaryContainer
              : scheme.onSurface;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Material(
            // un poco transparentes para que se vea la portada detrás (el
            // botón que espera el segundo toque sigue sólido para que resalte)
            color: armed ? bg : bg.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(28),
            child: InkWell(
              borderRadius: BorderRadius.circular(28),
              onTap: () => _tap(id, onConfirm),
              child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(armed ? Icons.touch_app_rounded : icon, size: size, color: fg),
                  Text(armed ? 'Otra vez' : label,
                      style: TextStyle(color: fg, fontSize: 16, fontWeight: armed ? FontWeight.w700 : null)),
                ]),
              ),
            ),
          ),
        ),
      );
    }

    final clock = FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Text(time,
            style: TextStyle(
              fontSize: 150,
              height: 1,
              fontWeight: FontWeight.w300,
              color: scheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            )),
        if (ampm != null) ...[
          const SizedBox(width: 10),
          Text(ampm, style: TextStyle(fontSize: 34, color: scheme.onSurfaceVariant)),
        ],
      ]),
    );

    final info = Column(mainAxisSize: MainAxisSize.min, children: [
      Text(date, style: text.titleLarge?.copyWith(color: scheme.onSurfaceVariant)),
      const SizedBox(height: 18),
      Row(children: [
        if (song != null) Cover(song.coverArt, size: 64, radius: 12),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(song?.title ?? 'Nada sonando',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
            Text(song?.artist ?? '',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleMedium?.copyWith(color: scheme.onSurfaceVariant)),
          ]),
        ),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        Icon(_vol == null || _vol!.cur == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            color: scheme.onSurfaceVariant),
        const SizedBox(width: 10),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: _vol?.fraction ?? 0,
              minHeight: 8,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
        ),
      ]),
    ]);

    final message = AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      child: Text(
        _msg ?? 'Toca dos veces cada botón',
        key: ValueKey(_msg),
        textAlign: TextAlign.center,
        style: text.bodyLarge?.copyWith(color: _msg == null ? scheme.onSurfaceVariant : scheme.tertiary),
      ),
    );

    final controls = Column(children: [
      Expanded(
        flex: 3,
        child: Row(children: [
          big('prev', Icons.skip_previous_rounded, 'Anterior', player.previous),
          big('play', player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              player.playing ? 'Pausa' : 'Reproducir', player.hasQueue ? player.togglePlay : _startMusic,
              primary: true, size: 80),
          big('next', Icons.skip_next_rounded, 'Siguiente', player.next),
        ]),
      ),
      Expanded(
        flex: 2,
        child: Row(children: [
          big('voldown', Icons.volume_down_rounded, 'Bajar', () => _changeVol(-1), size: 48),
          big('volup', Icons.volume_up_rounded, 'Subir', () => _changeVol(1), size: 48),
          big('output', Icons.speaker_group_rounded, 'Bocina', _output, size: 48),
          big('exit', Icons.close_rounded, 'Salir', () => Navigator.of(context).pop(), size: 48),
        ]),
      ),
    ]);

    return PopScope(
      // el gesto de atrás también se confunde con una gota: solo "Salir" cierra
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _show('Para salir toca Salir dos veces');
      },
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: Stack(fit: StackFit.expand, children: [
          // la portada de lo que suena, difuminada (quieta, para gastar menos pila)
          const CoverBackdrop(veil: 0.55),
          SafeArea(
          child: OrientationBuilder(builder: (context, o) {
            if (o == Orientation.landscape) {
              return Padding(
                padding: const EdgeInsets.all(12),
                child: Row(children: [
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      clock,
                      const SizedBox(height: 8),
                      info,
                      const SizedBox(height: 8),
                      message,
                    ]),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: controls),
                ]),
              );
            }
            return Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                const SizedBox(height: 12),
                clock,
                const SizedBox(height: 4),
                Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: info),
                const SizedBox(height: 12),
                message,
                const SizedBox(height: 8),
                Expanded(child: controls),
              ]),
            );
          }),
          ),
        ]),
      ),
    );
  }
}
