import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../state/player.dart';
import '../state/session.dart';

/// Fondo con la portada de lo que suena: muy difuminada y cubierta con el
/// color del tema (oscuro u claro) para que el texto se lea bien. Al cambiar
/// de canción la nueva portada entra con un fundido suave, ya descargada, sin
/// parpadeos. Sin canción o sin portada queda un degradado suave del tema.
class CoverBackdrop extends StatefulWidget {
  /// Qué tanto se tapa la portada con el color del tema (0 = nada, 1 = todo).
  final double veil;

  /// La portada se mueve muy despacio, como si respirara, para que el fondo
  /// se sienta vivo. Se queda quieta si el teléfono pide menos animaciones.
  final bool moving;

  const CoverBackdrop({super.key, this.veil = 0.6, this.moving = false});

  @override
  State<CoverBackdrop> createState() => _CoverBackdropState();
}

class _CoverBackdropState extends State<CoverBackdrop> with SingleTickerProviderStateMixin {
  late final AnimationController _drift =
      AnimationController(vsync: this, duration: const Duration(seconds: 28));
  String? _target; // portada pedida (la de la canción actual)
  String _shown = ''; // portada que se ve
  ImageProvider? _image;

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  ImageProvider? _provider(String id) {
    final uri = context.read<Session>().client?.coverUri(id, size: 300);
    if (uri == null) return null;
    // misma clave que Cover(size ≤ 300): comparte la caché en disco y sirve sin
    // conexión; se decodifica chiquita porque de todos modos va difuminada
    return ResizeImage(
      CachedNetworkImageProvider(uri.toString(), cacheKey: 'cover-$id-300'),
      width: 96,
    );
  }

  /// Descarga la portada nueva y solo entonces la cambia, para que el fundido
  /// vaya de una portada a la otra y no pase por un fondo vacío.
  void _want(String id) {
    if (!mounted || id == _target) return;
    _target = id;
    final p = id.isEmpty ? null : _provider(id);
    if (p == null) {
      setState(() {
        _shown = '';
        _image = null;
      });
      return;
    }
    var failed = false;
    precacheImage(p, context, onError: (_, _) => failed = true).then((_) {
      if (!mounted || _target != id) return;
      setState(() {
        _shown = failed ? '' : id;
        _image = failed ? null : p;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final id = context.select<Player, String>((p) => p.current?.coverArt ?? '');
    if (id != _target) WidgetsBinding.instance.addPostFrameCallback((_) => _want(id));

    final scheme = Theme.of(context).colorScheme;
    final move = widget.moving && !MediaQuery.disableAnimationsOf(context);
    if (move && !_drift.isAnimating) {
      _drift.repeat(reverse: true);
    } else if (!move && _drift.isAnimating) {
      _drift.stop();
    }

    final Widget layer = _image == null
        ? DecoratedBox(
            key: const ValueKey(''),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  scheme.primaryContainer.withValues(alpha: 0.55),
                  scheme.surface,
                  scheme.tertiaryContainer.withValues(alpha: 0.55),
                ],
              ),
            ),
          )
        : Image(
            key: ValueKey(_shown),
            image: _image!,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox(),
          );

    final art = AnimatedSwitcher(
      duration: const Duration(milliseconds: 900),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.expand, children: [...previous, ?current]),
      child: layer,
    );

    final v = widget.veil.clamp(0.0, 1.0);
    return RepaintBoundary(
      child: Stack(fit: StackFit.expand, children: [
        ColoredBox(color: scheme.surface),
        ClipRect(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40, tileMode: TileMode.clamp),
            child: AnimatedBuilder(
              animation: _drift,
              builder: (context, child) {
                // vaivén lento: acercarse un poco, girar apenas y desplazarse
                final t = Curves.easeInOutSine.transform(_drift.value);
                final size = MediaQuery.sizeOf(context);
                return Transform.translate(
                  offset: Offset(size.width * 0.06 * (t - 0.5), size.height * 0.04 * (0.5 - t)),
                  child: Transform.rotate(
                    angle: (t - 0.5) * math.pi / 60,
                    child: Transform.scale(scale: 1.35 + 0.12 * t, child: child),
                  ),
                );
              },
              child: art,
            ),
          ),
        ),
        // velo del color del tema: más fuerte arriba y abajo, donde va el texto
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                scheme.surface.withValues(alpha: math.min(1, v + 0.12)),
                scheme.surface.withValues(alpha: math.max(0, v - 0.08)),
                scheme.surface.withValues(alpha: math.min(1, v + 0.18)),
              ],
              stops: const [0, 0.4, 1],
            ),
          ),
        ),
      ]),
    );
  }
}

/// Envuelve las pantallas de las pestañas para que cada una lleve la portada
/// de fondo. El fondo va dentro de cada pantalla (no detrás de todas) para que
/// al abrir un álbum o una playlist la transición se vea limpia, sin que se
/// asome la pantalla anterior.
class CoverBackdropScope extends StatelessWidget {
  final Widget child;
  const CoverBackdropScope({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = theme.pageTransitionsTheme;
    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: Colors.transparent,
        appBarTheme: theme.appBarTheme.copyWith(backgroundColor: Colors.transparent),
        pageTransitionsTheme: PageTransitionsTheme(builders: {
          for (final p in TargetPlatform.values)
            p: _BackdropTransitions(base.builders[p] ?? const ZoomPageTransitionsBuilder()),
        }),
      ),
      child: child,
    );
  }
}

/// La misma transición de siempre, con la portada detrás de la pantalla.
class _BackdropTransitions extends PageTransitionsBuilder {
  final PageTransitionsBuilder inner;
  const _BackdropTransitions(this.inner);

  @override
  Duration get transitionDuration => inner.transitionDuration;

  @override
  Duration get reverseTransitionDuration => inner.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => inner.delegatedTransition;

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    return inner.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      Stack(fit: StackFit.expand, children: [
        const CoverBackdrop(veil: 0.78),
        child,
      ]),
    );
  }
}
