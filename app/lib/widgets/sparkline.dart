import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/pulse_theme.dart';

class SparkSeries {
  const SparkSeries(this.values, this.color);

  /// Oldest first; null marks a gap (no data for that sample).
  final List<double?> values;
  final Color color;
}

/// Lines with a soft gradient fill, newest sample at the right edge.
class Sparkline extends StatelessWidget {
  const Sparkline({
    super.key,
    required this.series,
    required this.capacity,
    this.height = 56,
    this.minY = 0,
    this.maxY,
    this.fill = true,
  });

  final List<SparkSeries> series;

  /// Number of samples the full width represents (e.g. 60 for 60 s at 1 s).
  final int capacity;
  final double height;
  final double minY;

  /// Fixed top of the scale; when null the scale fits the data (with headroom).
  final double? maxY;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: SparklinePainter(
          series: series,
          capacity: capacity,
          minY: minY,
          maxY: maxY,
          fill: fill,
          glow: t.glow,
          grid: t.track,
        ),
      ),
    );
  }
}

class SparklinePainter extends CustomPainter {
  SparklinePainter({
    required this.series,
    required this.capacity,
    required this.minY,
    required this.maxY,
    required this.fill,
    required this.glow,
    required this.grid,
  });

  final List<SparkSeries> series;
  final int capacity;
  final double minY;
  final double? maxY;
  final bool fill;
  final bool glow;
  final Color grid;

  double _top() {
    if (maxY != null) return maxY!;
    var m = minY;
    for (final s in series) {
      for (final v in s.values) {
        if (v != null && v > m) m = v;
      }
    }
    return m <= minY ? minY + 1 : m * 1.15;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final f in [0.0, 0.5, 1.0]) {
      final y = size.height * f;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    final top = _top();
    final span = math.max(1e-9, top - minY);
    final n = math.max(2, capacity);
    final dx = size.width / (n - 1);

    for (final s in series) {
      final values = s.values.length > n ? s.values.sublist(s.values.length - n) : s.values;
      final offset = n - values.length; // right-align: newest at the right edge
      final segments = <List<Offset>>[];
      var current = <Offset>[];
      for (var i = 0; i < values.length; i++) {
        final v = values[i];
        if (v == null) {
          if (current.isNotEmpty) segments.add(current);
          current = <Offset>[];
          continue;
        }
        final y = size.height - ((v - minY) / span).clamp(0.0, 1.0) * size.height;
        current.add(Offset((offset + i) * dx, y));
      }
      if (current.isNotEmpty) segments.add(current);

      for (final pts in segments) {
        if (pts.length == 1) {
          canvas.drawCircle(pts.first, 1.8, Paint()..color = s.color);
          continue;
        }
        final line = Path()..moveTo(pts.first.dx, pts.first.dy);
        for (final p in pts.skip(1)) {
          line.lineTo(p.dx, p.dy);
        }
        if (fill) {
          final area = Path.from(line)
            ..lineTo(pts.last.dx, size.height)
            ..lineTo(pts.first.dx, size.height)
            ..close();
          canvas.drawPath(
            area,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [s.color.withValues(alpha: 0.32), s.color.withValues(alpha: 0)],
              ).createShader(Offset.zero & size),
          );
        }
        final stroke = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round
          ..color = s.color;
        if (glow) {
          canvas.drawPath(
            line,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 4
              ..color = s.color.withValues(alpha: 0.45)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
          );
        }
        canvas.drawPath(line, stroke);
      }
    }
  }

  // Rebuilt once per snapshot with fresh lists; anything else (an ancestor animating)
  // reuses the same lists and skips the repaint.
  @override
  bool shouldRepaint(SparklinePainter old) {
    if (old.capacity != capacity || old.maxY != maxY || old.minY != minY || old.glow != glow) return true;
    if (old.series.length != series.length) return true;
    for (var i = 0; i < series.length; i++) {
      if (!identical(old.series[i].values, series[i].values) || old.series[i].color != series[i].color) {
        return true;
      }
    }
    return false;
  }
}
