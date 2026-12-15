import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart' show LoopMode;
import 'package:provider/provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api/models.dart';
import '../platform.dart';
import '../state/library.dart';
import '../state/lyrics.dart';
import '../state/player.dart';
import '../state/session.dart';
import '../state/system.dart';
import '../state/voice.dart';
import 'backdrop.dart';
import 'bath_mode.dart';
import 'pages.dart';
import 'sonidero.dart';
import 'wavy.dart';
import 'widgets.dart';

IconData modeIcon(PlayMode m) => switch (m) {
      PlayMode.shuffle => Icons.shuffle,
      PlayMode.dj => Icons.auto_awesome,
      PlayMode.ordered => Icons.format_list_numbered,
    };

/// Nombre de la ruta del reproductor grande (Ctrl+P lo abre y lo cierra en la PC).
const nowPlayingRouteName = '/reproductor';

void openNowPlaying(BuildContext context) {
  Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    settings: const RouteSettings(name: nowPlayingRouteName),
    transitionDuration: const Duration(milliseconds: 380),
    reverseTransitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (_, _, _) => const NowPlayingPage(),
    transitionsBuilder: (_, anim, _, child) => SlideTransition(
      position: Tween(begin: const Offset(0, 1), end: Offset.zero)
          .chain(CurveTween(curve: Curves.easeOutCubic))
          .animate(anim),
      child: child,
    ),
  ));
}

void openCarMode(BuildContext context) {
  Navigator.of(context, rootNavigator: true)
      .push(MaterialPageRoute(builder: (_) => const CarModePage(), fullscreenDialog: true));
}

/// Posición actual de 0 a 1, actualizada 4 veces por segundo.
class _Progress extends StatelessWidget {
  final Player player;
  final Widget Function(BuildContext, double value, double buffered) builder;
  const _Progress({required this.player, required this.builder});
  @override
  Widget build(BuildContext context) => StreamBuilder<Duration>(
        stream: player.positionStream,
        builder: (context, snap) {
          final dur = player.duration.inMilliseconds;
          final pos = snap.data?.inMilliseconds ?? 0;
          final v = dur > 0 ? (pos / dur).clamp(0.0, 1.0) : 0.0;
          final b = dur > 0 ? (player.bufferedPosition.inMilliseconds / dur).clamp(0.0, 1.0) : 0.0;
          return builder(context, v, b);
        },
      );
}

/// Mini reproductor flotante sobre las pestañas.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<Player>();
    final song = player.current;
    final scheme = Theme.of(context).colorScheme;
    return AnimatedSize(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      child: song == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
              child: Material(
                color: scheme.surfaceContainerHighest,
                elevation: 2,
                shadowColor: Colors.black26,
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: GestureDetector(
                  onVerticalDragEnd: (d) {
                    if ((d.primaryVelocity ?? 0) < -200) openNowPlaying(context);
                  },
                  child: InkWell(
                    onTap: () => openNowPlaying(context),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 0, 0),
                        child: Row(children: [
                          // desliza a los lados: la canción sigue al dedo
                          Expanded(
                            child: SizedBox(
                              height: 50,
                              child: QueuePager(
                                itemBuilder: (context, s, _) => Row(children: [
                                  Cover(s.coverArt, size: 46, radius: 12),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context).textTheme.titleSmall
                                                  ?.copyWith(fontWeight: FontWeight.w600)),
                                          Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context).textTheme.bodySmall
                                                  ?.copyWith(color: scheme.onSurfaceVariant)),
                                        ]),
                                  ),
                                ]),
                              ),
                            ),
                          ),
                          LikeButton(song: song),
                          PlayPauseButton(size: 30, compact: true),
                          IconButton(
                              iconSize: 28,
                              icon: const Icon(Icons.skip_next_rounded),
                              onPressed: player.next),
                        ]),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 2),
                        child: _Progress(
                          player: player,
                          builder: (_, v, b) => WavyProgress(
                            value: v,
                            playing: player.playing,
                            color: scheme.primary,
                            trackColor: scheme.outlineVariant,
                            height: 10,
                            amplitude: 2,
                            strokeWidth: 2.5,
                            showThumb: false,
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
    );
  }
}

/// Las canciones de la cola una junto a otra: arrastras y la actual se va
/// con el dedo mientras entra la siguiente (o la anterior). Al soltar, si
/// pasaste la mitad (o deslizaste rápido), cambia de canción.
class QueuePager extends StatefulWidget {
  final Widget Function(BuildContext context, Song song, bool isCurrent) itemBuilder;
  final double viewportFraction;
  const QueuePager({super.key, required this.itemBuilder, this.viewportFraction = 1});
  @override
  State<QueuePager> createState() => _QueuePagerState();
}

class _QueuePagerState extends State<QueuePager> {
  late final PageController _c = PageController(
    initialPage: context.read<Player>().currentQueuePosition,
    viewportFraction: widget.viewportFraction,
  );
  bool _touching = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// Si la canción cambió por otro lado (botones, Bluetooth, fin de canción),
  /// la página se desliza sola hasta ella.
  void _sync(int cur) {
    if (_touching || !_c.hasClients || !_c.position.hasContentDimensions) return;
    final page = _c.page ?? cur.toDouble();
    if ((page - cur).abs() < 0.01) return;
    if ((page - cur).abs() > 2) {
      _c.jumpToPage(cur);
    } else {
      _c.animateToPage(cur, duration: const Duration(milliseconds: 380), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<Player>();
    final cur = player.currentQueuePosition;
    final n = player.queueLength;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync(cur);
    });
    return NotificationListener<ScrollNotification>(
      onNotification: (note) {
        if (note is ScrollStartNotification && note.dragDetails != null) _touching = true;
        if (note is ScrollEndNotification) {
          final wasTouch = _touching;
          _touching = false;
          final page = (_c.page ?? cur.toDouble()).round();
          if (wasTouch && page != player.currentQueuePosition && page >= 0 && page < n) {
            HapticFeedback.selectionClick();
            player.jumpToQueuePosition(page);
          }
        }
        return false;
      },
      child: PageView.builder(
        controller: _c,
        itemCount: n,
        allowImplicitScrolling: true, // prepara la portada de al lado
        itemBuilder: (context, i) => AnimatedBuilder(
          animation: _c,
          builder: (context, child) {
            // la que se aleja se encoge y se desvanece un poco
            final page = _c.hasClients && _c.position.hasContentDimensions ? (_c.page ?? cur.toDouble()) : cur.toDouble();
            final d = (page - i).abs().clamp(0.0, 1.0);
            return Opacity(
              opacity: 1 - d * 0.45,
              child: Transform.scale(scale: 1 - d * 0.08, child: child),
            );
          },
          child: widget.itemBuilder(context, player.queueAt(i), i == cur),
        ),
      ),
    );
  }
}

/// Botón de reproducir/pausar que cambia de forma: círculo en pausa,
/// cuadrado redondeado mientras suena (estilo Android moderno).
class PlayPauseButton extends StatefulWidget {
  final double size;
  final bool compact;
  const PlayPauseButton({super.key, this.size = 32, this.compact = false});
  @override
  State<PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<PlayPauseButton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 250));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<Player>();
    final scheme = Theme.of(context).colorScheme;
    player.playing ? _c.forward() : _c.reverse();
    final icon = AnimatedIcon(icon: AnimatedIcons.play_pause, progress: _c, size: widget.size);
    if (widget.compact) {
      return IconButton(iconSize: widget.size, onPressed: player.togglePlay, icon: icon);
    }
    final box = widget.size * 1.9;
    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        player.togglePlay();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutBack,
        width: box,
        height: box,
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(player.playing ? box * 0.3 : box / 2),
          boxShadow: [
            BoxShadow(color: scheme.primary.withValues(alpha: 0.35), blurRadius: 18, offset: const Offset(0, 6)),
          ],
        ),
        child: Center(
          child: player.buffering && player.playing
              ? SizedBox(
                  width: widget.size * 0.8,
                  height: widget.size * 0.8,
                  child: CircularProgressIndicator(strokeWidth: 3, color: scheme.onPrimaryContainer))
              : IconTheme(data: IconThemeData(color: scheme.onPrimaryContainer), child: icon),
        ),
      ),
    );
  }
}

/// Pantalla completa del reproductor: fondo con la portada difuminada.
class NowPlayingPage extends StatelessWidget {
  const NowPlayingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<Player>();
    final song = player.current;
    final scheme = Theme.of(context).colorScheme;
    if (song == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) Navigator.of(context).maybePop();
      });
      return const Scaffold();
    }

    return Scaffold(
      extendBodyBehindAppBar: true,
      backgroundColor: scheme.surface,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 34),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(children: [
          Text('REPRODUCIENDO', style: Theme.of(context).textTheme.labelSmall?.copyWith(letterSpacing: 1.5)),
          Text(player.mode.label, style: Theme.of(context).textTheme.labelLarge),
        ]),
        centerTitle: true,
        actions: [
          // carro, baño y sonidero son del teléfono (Bluetooth, micrófono, pantalla)
          if (!isDesktop) ...[
            bathButton(context),
            IconButton(
              tooltip: 'Modo sonidero',
              icon: const Icon(Icons.campaign_outlined),
              onPressed: () => openSonidero(context),
            ),
            IconButton(
              tooltip: 'Modo carro',
              icon: const Icon(Icons.directions_car_outlined),
              onPressed: () => openCarMode(context),
            ),
          ],
          SongMenu(song: song),
        ],
      ),
      body: Stack(fit: StackFit.expand, children: [
        // fondo: la portada difuminada, moviéndose despacio
        const CoverBackdrop(veil: 0.55, moving: true),
        SafeArea(
          child: GestureDetector(
            onVerticalDragEnd: (d) {
              if ((d.primaryVelocity ?? 0) > 300) Navigator.of(context).pop();
            },
            child: LayoutBuilder(builder: (context, c) {
              final coverSize = (c.maxWidth - 48).clamp(120.0, c.maxHeight * 0.45);
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(children: [
                  const Spacer(),
                  GestureDetector(
                    onDoubleTap: () {
                      HapticFeedback.mediumImpact();
                      player.toggleLikeCurrent();
                    },
                    child: AnimatedScale(
                      // la portada se encoge un poco en pausa
                      scale: player.playing ? 1 : 0.9,
                      duration: const Duration(milliseconds: 350),
                      curve: Curves.easeOutBack,
                      child: SizedBox(
                        height: coverSize + 40,
                        // la portada sigue al dedo: desliza para cambiar de canción
                        child: QueuePager(
                          viewportFraction: 1,
                          itemBuilder: (_, s, _) => Center(
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(28),
                                boxShadow: const [
                                  BoxShadow(color: Colors.black38, blurRadius: 30, offset: Offset(0, 14)),
                                ],
                              ),
                              child: Cover(s.coverArt, size: coverSize, radius: 28),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Row(children: [
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        child: Column(
                          key: ValueKey(song.id),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(song.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.headlineSmall
                                    ?.copyWith(fontWeight: FontWeight.w700, height: 1.15)),
                            const SizedBox(height: 4),
                            Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(color: scheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                    ),
                    LikeButton(song: song, size: 32),
                  ]),
                  const SizedBox(height: 16),
                  _SeekBar(player: player),
                  const SizedBox(height: 12),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    IconButton(
                      tooltip: player.mode.label,
                      icon: Icon(modeIcon(player.mode),
                          color: switch (player.mode) {
                            PlayMode.dj => scheme.tertiary,
                            PlayMode.shuffle => scheme.primary,
                            PlayMode.ordered => null,
                          }),
                      onPressed: () {
                        player.cycleMode();
                        showMsg(context, switch (player.mode) {
                          PlayMode.shuffle => 'Aleatorio DJ: canciones que combinan',
                          PlayMode.dj => 'En orden',
                          PlayMode.ordered => 'Aleatorio: 100 % al azar',
                        });
                      },
                    ),
                    IconButton(
                        iconSize: 46,
                        icon: const Icon(Icons.skip_previous_rounded),
                        onPressed: player.previous),
                    const PlayPauseButton(size: 40),
                    IconButton(
                        iconSize: 46,
                        icon: const Icon(Icons.skip_next_rounded),
                        onPressed: player.next),
                    IconButton(
                      tooltip: 'Repetir',
                      icon: Icon(
                        player.loopMode == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                        color: player.loopMode == LoopMode.off ? null : scheme.primary,
                      ),
                      onPressed: player.cycleLoop,
                    ),
                  ]),
                  const SizedBox(height: 4),
                  // dónde suena: un toque abre la lista de bocinas/audífonos
                  if (!isDesktop) const OutputButton(),
                  const SizedBox(height: 4),
                  Row(children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () => showLyrics(context, song),
                        icon: const Icon(Icons.lyrics_outlined),
                        label: const Text('Letra'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () => showQueue(context),
                        icon: const Icon(Icons.queue_music_rounded),
                        label: const Text('Siguientes'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SleepButton(player: player),
                  ]),
                  const SizedBox(height: 12),
                ]),
              );
            }),
          ),
        ),
      ]),
    );
  }
}

/// Abre la lista de Android para elegir dónde suena la música (la misma del
/// botón de la derecha en la notificación), sin salir de la app.
Future<void> openOutputPicker(BuildContext context) async {
  final r = await SystemBridge.openOutputSwitcher();
  if (!context.mounted) return;
  if (r == 'bluetooth') {
    showMsg(context, 'Elige la bocina o los audífonos en Bluetooth');
  } else if (r == 'error') {
    showMsg(context, 'No se pudo abrir la lista de dispositivos');
  }
}

/// Muestra dónde suena la música (el teléfono o el aparato Bluetooth
/// conectado) y con un toque deja cambiarlo.
class OutputButton extends StatefulWidget {
  const OutputButton({super.key});
  @override
  State<OutputButton> createState() => _OutputButtonState();
}

class _OutputButtonState extends State<OutputButton> {
  List<String> _bt = List.of(SystemBridge.connectedBt);
  StreamSubscription<BtEvent>? _sub;

  @override
  void initState() {
    super.initState();
    _refresh();
    _sub = SystemBridge.bluetooth.listen((_) => _refresh());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final l = await SystemBridge.btDevices();
      if (mounted) setState(() => _bt = l);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final phone = _bt.isEmpty;
    return TextButton.icon(
      onPressed: () => openOutputPicker(context),
      icon: Icon(phone ? Icons.phone_android_rounded : Icons.speaker_rounded),
      label: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: Text(phone ? 'Este teléfono' : _bt.first,
              maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        const Icon(Icons.arrow_drop_down_rounded),
      ]),
    );
  }
}

/// Botón de modo dormir: luna sola, o luna + tiempo restante si está activo.
class SleepButton extends StatelessWidget {
  final Player player;
  const SleepButton({super.key, required this.player});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<Duration?>(
      valueListenable: player.sleepLeft,
      builder: (context, left, _) {
        final on = left != null;
        return FilledButton.tonal(
          style: FilledButton.styleFrom(
            backgroundColor: on ? scheme.tertiaryContainer : null,
            foregroundColor: on ? scheme.onTertiaryContainer : null,
            padding: const EdgeInsets.symmetric(horizontal: 16),
          ),
          onPressed: () => showSleepSheet(context, player),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(on ? Icons.bedtime_rounded : Icons.bedtime_outlined),
            if (on) ...[
              const SizedBox(width: 6),
              Text(formatDuration(left.inSeconds),
                  style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
            ],
          ]),
        );
      },
    );
  }
}

/// Hoja para elegir cuánto falta para dormir.
void showSleepSheet(BuildContext context, Player player) {
  const options = [3, 5, 7, 10, 15, 20, 30, 45, 60];
  showModalBottomSheet(
    context: context,
    showDragHandle: true,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      final text = Theme.of(context).textTheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: ValueListenableBuilder<Duration?>(
            valueListenable: player.sleepLeft,
            builder: (context, left, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Icon(Icons.bedtime_rounded, color: scheme.tertiary),
                  const SizedBox(width: 10),
                  Text('Modo dormir', style: text.titleLarge),
                ]),
                const SizedBox(height: 6),
                Text(
                  left == null
                      ? 'La música irá bajando poco a poco y se pausará al terminar el tiempo.'
                      : 'Se pausa en ${formatDuration(left.inSeconds)}. El volumen ya va bajando.',
                  style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                if (left == null)
                  Wrap(spacing: 10, runSpacing: 10, children: [
                    for (final m in options)
                      ActionChip(
                        label: Text('$m min'),
                        onPressed: () {
                          player.startSleep(Duration(minutes: m));
                          Navigator.pop(context);
                        },
                      ),
                  ])
                else
                  Row(children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () => player.addSleep(const Duration(minutes: 5)),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('5 min más'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          player.cancelSleep();
                          Navigator.pop(context);
                        },
                        icon: const Icon(Icons.close_rounded),
                        label: const Text('Apagar'),
                      ),
                    ),
                  ]),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _SeekBar extends StatefulWidget {
  final Player player;
  const _SeekBar({required this.player});
  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    final scheme = Theme.of(context).colorScheme;
    final total = p.duration.inSeconds;
    return _Progress(
      player: p,
      builder: (context, v, b) {
        final shown = _drag ?? v;
        return Column(children: [
          WavyProgress(
            value: v,
            buffered: b,
            playing: p.playing,
            color: scheme.primary,
            trackColor: scheme.onSurface.withValues(alpha: 0.15),
            height: 30,
            amplitude: 4,
            strokeWidth: 4,
            onChanged: (x) => setState(() => _drag = x),
            onChangeEnd: (x) {
              setState(() => _drag = null);
              p.seek(Duration(milliseconds: (x * p.duration.inMilliseconds).round()));
            },
          ),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(formatDuration((shown * total).round()), style: Theme.of(context).textTheme.bodySmall),
            Text(formatDuration(total), style: Theme.of(context).textTheme.bodySmall),
          ]),
        ]);
      },
    );
  }
}

/// Hoja con las canciones que siguen.
void showQueue(BuildContext context) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (ctx, scroll) {
        final player = ctx.watch<Player>();
        final q = player.queue;
        final cur = player.currentQueuePosition;
        final scheme = Theme.of(ctx).colorScheme;
        final text = Theme.of(ctx).textTheme;
        final upcoming = q.length - cur - 1;
        if (q.isEmpty) return const Center(child: Text('No hay nada en la cola'));
        final now = q[cur];
        return Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
            child: Row(children: [
              Expanded(child: Text('Sonando', style: text.titleMedium)),
              TextButton.icon(
                onPressed: () => addToPlaylistDialog(ctx, q.sublist(cur)),
                icon: const Icon(Icons.playlist_add),
                label: const Text('Guardar como playlist'),
              ),
            ]),
          ),
          ListTile(
            leading: Cover(now.coverArt, size: 48),
            title: Text(now.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600)),
            subtitle: Text(now.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Icon(Icons.graphic_eq, color: scheme.primary),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(children: [
              Expanded(child: Text('Siguientes · $upcoming', style: text.titleMedium)),
              Text('Arrastra ≡ para mover · desliza para quitar',
                  style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ]),
          ),
          Expanded(
            child: ReorderableListView.builder(
              scrollController: scroll,
              buildDefaultDragHandles: false,
              itemCount: upcoming,
              onReorderItem: (from, to) => player.moveInQueue(cur + 1 + from, cur + 1 + to),
              proxyDecorator: (child, _, _) => Material(
                elevation: 6,
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
                child: child,
              ),
              itemBuilder: (_, j) {
                final i = cur + 1 + j;
                final s = q[i];
                return Dismissible(
                  key: ValueKey('q$i-${s.id}-${q.length}'),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    color: scheme.errorContainer,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 24),
                    child: Icon(Icons.delete_outline, color: scheme.onErrorContainer),
                  ),
                  onDismissed: (_) => player.removeFromQueuePosition(i),
                  child: ListTile(
                    contentPadding: const EdgeInsets.only(left: 16, right: 4),
                    leading: Cover(s.coverArt, size: 44),
                    title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => player.jumpToQueuePosition(i),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        tooltip: 'Que suene después de esta',
                        icon: const Icon(Icons.vertical_align_top_rounded),
                        onPressed: j == 0 ? null : () => player.moveInQueue(i, cur + 1),
                      ),
                      ReorderableDragStartListener(
                        index: j,
                        child: const Padding(
                          padding: EdgeInsets.all(12),
                          child: Icon(Icons.drag_handle_rounded),
                        ),
                      ),
                    ]),
                  ),
                );
              },
            ),
          ),
        ]);
      },
    ),
  );
}

// =====================================================================
// MODO CARRO: botones enormes, pantalla siempre encendida
// =====================================================================
class CarModePage extends StatefulWidget {
  const CarModePage({super.key});

  /// Para no abrirlo dos veces cuando se conecta el carro.
  static bool isOpen = false;

  @override
  State<CarModePage> createState() => _CarModePageState();
}

class _CarModePageState extends State<CarModePage> {
  Volume? _vol;
  Timer? _volTimer;
  List<String> _bt = [];
  StreamSubscription<BtEvent>? _btSub;
  String? _msg;
  Timer? _msgTimer;
  bool _listening = false;
  StreamSubscription<Heard>? _heardSub;
  StreamSubscription<String>? _handsErrSub;
  DateTime? _armedUntil; // dijo solo "Versachi": la siguiente frase es la orden
  bool _running = false;
  DateTime _now = DateTime.now();
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    CarModePage.isOpen = true;
    // la hora siempre a la vista; se repinta solo cuando cambia el minuto
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      final n = DateTime.now();
      if (mounted && (n.minute != _now.minute || n.hour != _now.hour)) setState(() => _now = n);
    });
    WakelockPlus.enable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _refreshVol();
    // por si cambian el volumen con los botones del teléfono o del carro
    _volTimer = Timer.periodic(const Duration(milliseconds: 1500), (_) => _refreshVol());
    _refreshBt();
    _btSub = SystemBridge.bluetooth.listen((_) => _refreshBt());
    _heardSub = SystemBridge.heard.listen(_onHeard);
    _handsErrSub = SystemBridge.handsFreeErrors.listen((m) {
      if (!mounted) return;
      _show(m);
      context.read<Session>().setHandsFree(false);
    });
    if (context.read<Session>().handsFree) SystemBridge.handsFree(true);
  }

  Future<void> _setHandsFree(bool on) async {
    await context.read<Session>().setHandsFree(on);
    _armedUntil = null;
    final started = await SystemBridge.handsFree(on);
    if (!mounted) return;
    if (on) {
      _show(started
          ? 'Te escucho. Di: "Versachi, cambia de canción"'
          : 'Dale permiso al micrófono para escuchar "Versachi"');
    } else {
      _show('Ya no escucho "Versachi"');
    }
  }

  /// Cada frase que oye el micrófono: si empieza con "Versachi", es una orden.
  Future<void> _onHeard(Heard h) async {
    if (!mounted || _running) return;
    final cmds = [for (final t in h.texts) VoiceCommands.afterWake(t)].whereType<String>().toList();
    if (!h.isFinal) {
      if (cmds.isNotEmpty && _msg != '🎙 Versachi…') _show('🎙 Versachi…');
      return;
    }
    List<String> order;
    final full = cmds.where((c) => c.isNotEmpty).toList();
    if (full.isNotEmpty) {
      order = full;
    } else if (cmds.isNotEmpty) {
      // solo dijo "Versachi": esperar la orden unos segundos
      _armedUntil = DateTime.now().add(const Duration(seconds: 8));
      HapticFeedback.mediumImpact();
      _show('🎙 ¿Sí? Te escucho…');
      return;
    } else if (_armedUntil != null && DateTime.now().isBefore(_armedUntil!)) {
      order = h.texts;
    } else {
      return; // conversación normal, no era para mí
    }
    _armedUntil = null;
    _running = true;
    try {
      HapticFeedback.mediumImpact();
      final voice = VoiceCommands(context.read<Player>(), context.read<Library>(),
          context.read<Lyrics>(), context.read<Session>());
      final r = await voice.run(order);
      if (mounted) _show('“${order.first}”  →  $r');
      _refreshVol();
    } finally {
      _running = false;
    }
  }

  @override
  void dispose() {
    CarModePage.isOpen = false;
    _heardSub?.cancel();
    _handsErrSub?.cancel();
    SystemBridge.handsFree(false);
    _volTimer?.cancel();
    _clock?.cancel();
    _msgTimer?.cancel();
    _btSub?.cancel();
    WakelockPlus.disable();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _refreshVol() async {
    try {
      final v = await SystemBridge.getVolume();
      if (mounted && (v.cur != _vol?.cur || v.max != _vol?.max)) setState(() => _vol = v);
    } catch (_) {}
  }

  Future<void> _refreshBt() async {
    try {
      final l = await SystemBridge.btDevices();
      if (mounted) setState(() => _bt = l);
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
    _msgTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _msg = null);
    });
  }

  Future<void> _voice() async {
    if (_listening) return;
    setState(() => _listening = true);
    final hands = context.read<Session>().handsFree;
    try {
      if (hands) await SystemBridge.handsFree(false);
      final heard = await SystemBridge.listen();
      if (!mounted || heard == null || heard.isEmpty) return;
      final voice = VoiceCommands(context.read<Player>(), context.read<Library>(),
          context.read<Lyrics>(), context.read<Session>());
      final r = await voice.run(heard);
      if (mounted) _show('“${heard.first}”  →  $r');
      _refreshVol();
    } on PlatformException catch (e) {
      if (mounted) _show(e.message ?? 'No se pudo usar el micrófono');
    } finally {
      if (hands && mounted) SystemBridge.handsFree(true);
      if (mounted) setState(() => _listening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<Player>();
    final session = context.watch<Session>();
    final song = player.current;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final liked = song != null && session.isLiked(song.id);

    Widget big(IconData icon, VoidCallback? onTap,
            {Color? bg, Color? fg, String? label, double size = 72}) =>
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Material(
              // un poco transparentes para que se vea la portada detrás
              color: (bg ?? scheme.surfaceContainerHigh).withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(28),
              child: InkWell(
                borderRadius: BorderRadius.circular(28),
                onTap: onTap == null
                    ? null
                    : () {
                        HapticFeedback.mediumImpact();
                        onTap();
                      },
                child: Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: size, color: fg ?? scheme.onSurface),
                    if (label != null)
                      Text(label, style: TextStyle(color: fg ?? scheme.onSurface, fontSize: 16)),
                  ]),
                ),
              ),
            ),
          ),
        );

    return Scaffold(
      backgroundColor: scheme.surface,
      body: Stack(fit: StackFit.expand, children: [
        // la portada de lo que suena, difuminada y moviéndose despacio
        const CoverBackdrop(veil: 0.5, moving: true),
        SafeArea(
        child: OrientationBuilder(builder: (context, o) {
          final portrait = o == Orientation.portrait;
          final h24 = MediaQuery.alwaysUse24HourFormatOf(context);
          final hour = h24 ? _now.hour : (_now.hour % 12 == 0 ? 12 : _now.hour % 12);
          final clock = Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('${h24 ? hour.toString().padLeft(2, '0') : hour}:${_now.minute.toString().padLeft(2, '0')}',
                    style: (portrait ? text.displayMedium : text.displaySmall)?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: scheme.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    )),
                if (!h24) ...[
                  const SizedBox(width: 6),
                  Text(_now.hour < 12 ? 'a. m.' : 'p. m.',
                      style: text.titleLarge?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ]);
          final info = Row(children: [
            if (song != null) Cover(song.coverArt, size: 72, radius: 12),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(song?.title ?? 'Nada sonando',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
                Text(song?.artist ?? 'Toca Aleatorio o el micrófono',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleLarge?.copyWith(color: scheme.onSurfaceVariant)),
              ]),
            ),
            // en horizontal la hora va junto a la canción; en vertical, arriba
            if (!portrait) ...[clock, const SizedBox(width: 8)],
            IconButton(
              iconSize: 36,
              tooltip: 'Salir del modo carro',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ]);

          // barra de volumen + aviso del Bluetooth del carro
          final vol = _vol;
          final status = Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Row(children: [
              Icon(vol == null || vol.cur == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  color: scheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: vol?.fraction ?? 0,
                    minHeight: 10,
                    backgroundColor: scheme.surfaceContainerHighest,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 48,
                child: Text(vol == null ? '' : '${(vol.fraction * 100).round()} %',
                    textAlign: TextAlign.end, style: text.titleMedium),
              ),
            ]),
          );

          final carChips = Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                  child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    // dónde suena (el carro, una bocina o el teléfono); un toque lo cambia
                    const OutputButton(),
                    FilterChip(
                      avatar: Icon(session.handsFree ? Icons.hearing_rounded : Icons.hearing_disabled_rounded,
                          size: 18),
                      label: Text(session.handsFree ? 'Escuchando “Versachi”' : 'Escuchar “Versachi”'),
                      selected: session.handsFree,
                      onSelected: _setHandsFree,
                    ),
                    if (_bt.isNotEmpty)
                      FilterChip(
                        avatar: const Icon(Icons.swap_horiz_rounded, size: 18),
                        label: const Text('Mi carro muestra título y artista al revés'),
                        selected: session.swapCarText,
                        onSelected: session.setSwapCarText,
                      ),
                    for (final name in _bt)
                      FilterChip(
                        avatar: const Icon(Icons.directions_car_rounded, size: 18),
                        label: Text('Abrir solo al conectar a “$name”'),
                        selected: session.carDevices.contains(name),
                        onSelected: (v) => session.setCarDevice(name, v),
                      ),
                  ]),
                );

          final message = AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: _msg == null
                ? const SizedBox(width: double.infinity)
                : Container(
                    key: ValueKey(_msg),
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(6, 6, 6, 0),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Text(_msg!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleMedium?.copyWith(color: scheme.onSecondaryContainer)),
                  ),
          );

          final mainRow = Row(children: [
            big(Icons.skip_previous_rounded, player.hasQueue ? player.previous : null),
            big(player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                player.hasQueue ? player.togglePlay : () => _start(context, PlayMode.shuffle),
                bg: scheme.primaryContainer, fg: scheme.onPrimaryContainer),
            big(Icons.skip_next_rounded, player.hasQueue ? player.next : null),
          ]);

          final secondRow = Row(children: [
            big(liked ? Icons.favorite : Icons.favorite_border,
                song == null ? null : player.toggleLikeCurrent,
                fg: liked ? scheme.tertiary : null,
                label: portrait ? (liked ? 'Te gusta' : 'Me gusta') : null,
                size: portrait ? 64 : 48),
            big(Icons.shuffle_rounded, () => _start(context, PlayMode.shuffle),
                label: portrait ? 'Aleatorio' : null, size: portrait ? 64 : 48),
            big(Icons.auto_awesome, () => _start(context, PlayMode.dj),
                label: portrait ? 'DJ' : null,
                bg: scheme.tertiaryContainer,
                fg: scheme.onTertiaryContainer,
                size: portrait ? 64 : 48),
          ]);

          final voiceRow = Row(children: [
            big(Icons.volume_down_rounded, () => _changeVol(-1),
                label: portrait ? 'Bajar' : null, size: portrait ? 64 : 48),
            big(_listening ? Icons.graphic_eq_rounded : Icons.mic_rounded, _voice,
                label: portrait ? 'Hablar' : null,
                bg: scheme.secondaryContainer,
                fg: scheme.onSecondaryContainer,
                size: portrait ? 64 : 48),
            big(Icons.volume_up_rounded, () => _changeVol(1),
                label: portrait ? 'Subir' : null, size: portrait ? 64 : 48),
          ]);

          return Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              if (portrait) Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 0), child: clock),
              Padding(padding: const EdgeInsets.fromLTRB(8, 4, 0, 8), child: info),
              status,
              carChips,
              message,
              if (portrait) ...[
                Expanded(flex: 3, child: mainRow),
                Expanded(flex: 2, child: secondRow),
                Expanded(flex: 2, child: voiceRow),
              ] else
                Expanded(
                  child: Row(children: [
                    Expanded(flex: 3, child: mainRow),
                    Expanded(
                        flex: 2,
                        child: Column(children: [
                          Expanded(child: secondRow),
                          Expanded(child: voiceRow),
                        ])),
                  ]),
                ),
            ]),
          );
        }),
        ),
      ]),
    );
  }

  /// Toda la biblioteca en aleatorio o en modo DJ.
  void _start(BuildContext context, PlayMode mode) {
    final songs = context.read<Library>().songs;
    if (songs.isEmpty) return;
    context.read<Player>().playSongs(songs, mode: mode);
  }
}
