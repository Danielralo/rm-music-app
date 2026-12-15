import 'dart:math';

import 'package:flutter/material.dart';

/// Barra de progreso ondulada ("serpiente"): la parte ya escuchada es una
/// onda que se mueve mientras suena y se aplana suavemente en pausa.
class WavyProgress extends StatefulWidget {
  final double value; // 0..1
  final double buffered; // 0..1
  final bool playing;
  final Color color;
  final Color trackColor;
  final double height;
  final double amplitude;
  final double strokeWidth;
  final bool showThumb;
  final ValueChanged<double>? onChanged; // mientras arrastra
  final ValueChanged<double>? onChangeEnd; // al soltar

  const WavyProgress({
    super.key,
    required this.value,
    required this.playing,
    required this.color,
    required this.trackColor,
    this.buffered = 0,
    this.height = 32,
    this.amplitude = 4,
    this.strokeWidth = 4,
    this.showThumb = true,
    this.onChanged,
    this.onChangeEnd,
  });

  @override
  State<WavyProgress> createState() => _WavyProgressState();
}

class _WavyProgressState extends State<WavyProgress> with TickerProviderStateMixin {
  late final AnimationController _phase =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));
  late final AnimationController _amp = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 400), value: widget.playing ? 1 : 0);
  double? _drag;

  @override
  void initState() {
    super.initState();
    if (widget.playing) _phase.repeat();
  }

  @override
  void didUpdateWidget(WavyProgress old) {
    super.didUpdateWidget(old);
    if (widget.playing != old.playing) {
      if (widget.playing) {
        _phase.repeat();
        _amp.forward();
      } else {
        _amp.reverse().whenComplete(() {
          if (!widget.playing) _phase.stop();
        });
      }
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    _amp.dispose();
    super.dispose();
  }

  double _toValue(Offset local, double width) => (local.dx / width).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final interactive = widget.onChangeEnd != null;
    return LayoutBuilder(builder: (context, c) {
      final paint = RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([_phase, _amp]),
          builder: (_, _) => CustomPaint(
            size: Size(c.maxWidth, widget.height),
            painter: _WavePainter(
              value: _drag ?? widget.value,
              buffered: widget.buffered,
              phase: _phase.value,
              amp: widget.amplitude * Curves.easeInOut.transform(_amp.value),
              color: widget.color,
              trackColor: widget.trackColor,
              stroke: widget.strokeWidth,
              thumb: widget.showThumb,
              dragging: _drag != null,
            ),
          ),
        ),
      );
      if (!interactive) return paint;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (d) => setState(() => _drag = _toValue(d.localPosition, c.maxWidth)),
        onHorizontalDragUpdate: (d) {
          setState(() => _drag = _toValue(d.localPosition, c.maxWidth));
          widget.onChanged?.call(_drag!);
        },
        onHorizontalDragEnd: (_) {
          final v = _drag;
          setState(() => _drag = null);
          if (v != null) widget.onChangeEnd!(v);
        },
        onTapUp: (d) => widget.onChangeEnd!(_toValue(d.localPosition, c.maxWidth)),
        child: paint,
      );
    });
  }
}

class _WavePainter extends CustomPainter {
  final double value, buffered, phase, amp, stroke;
  final Color color, trackColor;
  final bool thumb, dragging;

  _WavePainter({
    required this.value,
    required this.buffered,
    required this.phase,
    required this.amp,
    required this.color,
    required this.trackColor,
    required this.stroke,
    required this.thumb,
    required this.dragging,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final x = (value.clamp(0.0, 1.0)) * size.width;
    const wavelength = 28.0;

    // pista restante (recta)
    final track = Paint()
      ..color = trackColor
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    if (x < size.width - 2) {
      canvas.drawLine(Offset(min(x + 6, size.width), cy), Offset(size.width, cy), track);
    }
    // parte ya cargada, un poco más visible
    final b = buffered.clamp(0.0, 1.0) * size.width;
    if (b > x + 6) {
      canvas.drawLine(Offset(x + 6, cy), Offset(b, cy),
          track..color = Color.lerp(trackColor, color, 0.25)!);
    }

    // parte escuchada: onda
    if (x > 0) {
      final path = Path()..moveTo(0, cy);
      for (double px = 0; px <= x; px += 1.5) {
        // la onda se suaviza en los extremos para no "cortarse"
        final edge = min(1.0, min(px, x - px) / 12);
        final y = cy + sin((px / wavelength - phase) * 2 * pi) * amp * edge;
        path.lineTo(px, y);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..strokeWidth = stroke
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // indicador: barrita vertical redondeada (estilo Android moderno)
    if (thumb) {
      final h = dragging ? size.height * 0.85 : size.height * 0.6;
      final w = dragging ? 7.0 : 5.0;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(x, cy), width: w, height: h), Radius.circular(w)),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) =>
      o.value != value ||
      o.phase != phase ||
      o.amp != amp ||
      o.buffered != buffered ||
      o.color != color ||
      o.dragging != dragging;
}
