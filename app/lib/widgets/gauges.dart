import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../state/thresholds.dart';
import '../theme/pulse_theme.dart';

/// Values glide to new readings over ~400 ms with an ease-out curve.
const Duration kValueAnimation = Duration(milliseconds: 400);
const Curve kValueCurve = Curves.easeOutCubic;

/// Animates a nullable number. While the value is null the builder gets null.
class AnimatedValue extends StatelessWidget {
  const AnimatedValue({super.key, required this.value, required this.builder});

  final double? value;
  final Widget Function(BuildContext context, double? value) builder;

  @override
  Widget build(BuildContext context) {
    if (value == null) return builder(context, null);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: value),
      duration: kValueAnimation,
      curve: kValueCurve,
      builder: (context, v, _) => builder(context, v),
    );
  }
}

/// Primary-number text: at least 28 sp, tabular digits so counting doesn't wobble.
TextStyle bigNumberStyle(BuildContext context, {double size = 30, Color? color}) {
  final t = PulseTheme.of(context);
  return TextStyle(
    fontSize: math.max(28, size),
    fontWeight: FontWeight.w700,
    height: 1.0,
    color: color ?? t.text,
    fontFamily: t.fontFamily,
    fontFeatures: const [FontFeature.tabularFigures()],
    shadows: t.glow && color != null ? [Shadow(color: color.withValues(alpha: 0.6), blurRadius: 12)] : null,
  );
}

TextStyle smallStyle(BuildContext context, {Color? color, double size = 12.5, FontWeight? weight}) {
  final t = PulseTheme.of(context);
  return TextStyle(
    fontSize: size,
    color: color ?? t.textDim,
    fontWeight: weight,
    fontFamily: t.fontFamily,
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}

// --- radial gauge ---------------------------------------------------------------------

/// A 270° arc gauge. The filled arc is a green -> amber -> red sweep placed against the
/// thresholds, with an optional soft glow. [value] is in the same units as [max].
/// Top of every temperature scale (gauges and charts), in °C.
const double kTempGaugeMaxC = 120;

class RadialGauge extends StatelessWidget {
  const RadialGauge({
    super.key,
    required this.value,
    required this.threshold,
    this.max = 100,
    this.size = 150,
    this.stroke = 12,
    this.child,
  });

  final double? value;
  final Limits threshold;
  final double max;
  final double size;
  final double stroke;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return SizedBox.square(
      dimension: size,
      child: AnimatedValue(
        value: value,
        builder: (context, v) => CustomPaint(
          painter: GaugePainter(
            fraction: v == null ? null : (v / max).clamp(0.0, 1.0),
            warnAt: (threshold.warn / max).clamp(0.0, 1.0),
            critAt: (threshold.crit / max).clamp(0.0, 1.0),
            colors: t.levels,
            track: t.track,
            stroke: stroke,
            glow: t.glow,
          ),
          child: Center(child: child),
        ),
      ),
    );
  }
}

class GaugePainter extends CustomPainter {
  GaugePainter({
    required this.fraction,
    required this.warnAt,
    required this.critAt,
    required this.colors,
    required this.track,
    required this.stroke,
    required this.glow,
  });

  final double? fraction;
  final double warnAt;
  final double critAt;
  final LevelColors colors;
  final Color track;
  final double stroke;
  final bool glow;

  static const double start = math.pi * 3 / 4;
  static const double sweep = math.pi * 3 / 2;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: size.shortestSide / 2 - stroke / 2 - (glow ? 4 : 0),
    );
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawArc(rect, start, sweep, false, trackPaint);

    // Limits ticks.
    final tick = Paint()
      ..color = track.withValues(alpha: 1)
      ..strokeWidth = 2;
    for (final f in [warnAt, critAt]) {
      final a = start + sweep * f;
      final r1 = rect.width / 2 + stroke / 2 + 2;
      final r2 = r1 + 5;
      final c = rect.center;
      canvas.drawLine(
        c + Offset(math.cos(a) * r1, math.sin(a) * r1),
        c + Offset(math.cos(a) * r2, math.sin(a) * r2),
        tick..color = (f == warnAt ? colors.warn : colors.crit).withValues(alpha: 0.7),
      );
    }

    final frac = fraction;
    if (frac == null || frac <= 0) return;
    final rampStart = math.max(0.0, warnAt - (critAt - warnAt));
    // The gradient spans the full circle so the round cap just before the start (which
    // wraps to the end of the circle) stays green instead of picking up the red end.
    const k = sweep / (2 * math.pi);
    final shader = SweepGradient(
      startAngle: 0,
      endAngle: 2 * math.pi,
      colors: [colors.ok, colors.ok, colors.warn, colors.crit, colors.crit, colors.ok, colors.ok],
      stops: [0, rampStart * k, warnAt * k, critAt * k, (1 + k) / 2, (1 + k) / 2 + 0.001, 1],
      transform: const GradientRotation(start),
    ).createShader(rect);
    final valuePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = shader;
    final angle = sweep * frac;
    if (glow) {
      canvas.drawArc(
        rect,
        start,
        angle,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke * 1.6
          ..strokeCap = StrokeCap.round
          ..shader = shader
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7)
          ..color = Colors.white.withValues(alpha: 0.55),
      );
    }
    canvas.drawArc(rect, start, angle, false, valuePaint);
    // Bright tip.
    final a = start + angle;
    final tip = rect.center + Offset(math.cos(a), math.sin(a)) * (rect.width / 2);
    canvas.drawCircle(tip, stroke * 0.28, Paint()..color = Colors.white.withValues(alpha: 0.9));
  }

  @override
  bool shouldRepaint(GaugePainter old) =>
      old.fraction != fraction ||
      old.warnAt != warnAt ||
      old.critAt != critAt ||
      old.colors != colors ||
      old.track != track ||
      old.glow != glow;
}

// --- linear meter ---------------------------------------------------------------------

/// A horizontal bar (VRAM, drive usage, per-core load).
class Meter extends StatelessWidget {
  const Meter({super.key, required this.fraction, this.color, this.height = 8, this.threshold});

  /// 0..1, or null for "unknown" (empty track).
  final double? fraction;
  final Color? color;
  final double height;

  /// When set, the bar is coloured by level, with the fraction read as 0..100 %.
  final Limits? threshold;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return AnimatedValue(
      value: fraction,
      builder: (context, f) {
        final c = color ?? (threshold != null ? t.levels.blend(f == null ? null : f * 100, threshold!) : t.accent);
        return CustomPaint(
          size: Size(double.infinity, height),
          painter: _MeterPainter(f?.clamp(0.0, 1.0), c, t.track, t.glow),
        );
      },
    );
  }
}

class _MeterPainter extends CustomPainter {
  _MeterPainter(this.fraction, this.color, this.track, this.glow);

  final double? fraction;
  final Color color;
  final Color track;
  final bool glow;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular(size.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, r), Paint()..color = track);
    final f = fraction;
    if (f == null || f <= 0) return;
    final bar = RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, size.width * f, size.height), r);
    if (glow) {
      canvas.drawRRect(
        bar,
        Paint()
          ..color = color.withValues(alpha: 0.5)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }
    canvas.drawRRect(bar, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_MeterPainter old) =>
      old.fraction != fraction || old.color != color || old.track != track || old.glow != glow;
}

/// Thin vertical bars, one per core.
class CoreBars extends StatelessWidget {
  const CoreBars({super.key, required this.loads, required this.threshold, this.height = 34});

  final List<double> loads;
  final Limits threshold;
  final double height;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return SizedBox(
      height: height,
      child: TweenAnimationBuilder<List<double>>(
        tween: _ListTween(end: loads),
        duration: kValueAnimation,
        curve: kValueCurve,
        builder: (context, v, _) => CustomPaint(
          size: Size(double.infinity, height),
          painter: _CoreBarsPainter(v, threshold, t.levels, t.track),
        ),
      ),
    );
  }
}

class _ListTween extends Tween<List<double>> {
  _ListTween({super.end});

  @override
  List<double> lerp(double t) {
    final b = end ?? const [];
    final a = begin ?? b;
    return [for (var i = 0; i < b.length; i++) (i < a.length ? a[i] : 0) + (b[i] - (i < a.length ? a[i] : 0)) * t];
  }
}

class _CoreBarsPainter extends CustomPainter {
  _CoreBarsPainter(this.loads, this.threshold, this.colors, this.track);

  final List<double> loads;
  final Limits threshold;
  final LevelColors colors;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    if (loads.isEmpty) return;
    const gap = 2.0;
    final w = (size.width - gap * (loads.length - 1)) / loads.length;
    for (var i = 0; i < loads.length; i++) {
      final x = i * (w + gap);
      final r = Radius.circular(math.min(2, w / 2));
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, 0, w, size.height), r), Paint()..color = track);
      final h = size.height * (loads[i] / 100).clamp(0.0, 1.0);
      if (h <= 0) continue;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(x, size.height - h, w, h), r),
        Paint()..color = colors.blend(loads[i], threshold),
      );
    }
  }

  @override
  bool shouldRepaint(_CoreBarsPainter old) =>
      !identical(old.loads, loads) || old.threshold != threshold || old.colors != colors;
}
