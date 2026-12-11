import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../state/app_settings.dart';
import '../state/history.dart';
import '../state/thresholds.dart';
import '../theme/pulse_theme.dart';
import '../util/format.dart';
import 'dash_card.dart';
import 'gauges.dart';
import 'media_view.dart';

/// The short side of the Glance layout in its own units. Everything is laid out at this
/// size (the long side follows the screen's shape) and then scaled to fill the screen.
const double kGlanceRef = 400;

/// Display mode's "Glance" layout: CPU and GPU load rings with their temperatures, a 60 s
/// temperature chart, a clock and the user's GIF. Landscape puts the clock and GIF on the
/// right; portrait stacks them.
class GlanceView extends StatelessWidget {
  const GlanceView({super.key, required this.data, this.hiddenGpus = const {}, this.now});

  final DashData data;

  /// GPUs (keys from [gpuKeys]) to skip: Glance shows the first GPU not in this set.
  final Set<String> hiddenGpus;

  int? get _gpu {
    final shown = shownGpuIndices(data.snapshot.gpus.map((g) => g.name), hiddenGpus);
    return shown.isEmpty ? null : shown.first;
  }

  /// For tests and screenshots: a fixed time instead of the live clock.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        if (!c.biggest.isFinite || c.biggest.isEmpty) return const SizedBox();
        final k = c.biggest.shortestSide / kGlanceRef;
        final landscape = c.maxWidth >= c.maxHeight;
        return FittedBox(
          child: SizedBox(
            width: c.maxWidth / k,
            height: c.maxHeight / k,
            child: landscape ? _landscape(context) : _portrait(context),
          ),
        );
      },
    );
  }

  Widget _chart(BuildContext context) =>
      _Chart(spec: GlanceChartSpec.of(data, PulseTheme.of(context), gpu: _gpu), capacity: data.samplesFor(60));

  Widget _caption(BuildContext context) =>
      _ChartCaption(text: GlanceChartSpec.of(data, PulseTheme.of(context), gpu: _gpu).caption);

  Widget _landscape(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 16, 16, 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _Rings(data: data, gpu: _gpu)),
              const SizedBox(height: 12),
              SizedBox(height: 72, child: _chart(context)),
              const SizedBox(height: 10),
              _caption(context),
            ],
          ),
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Clock(now: now, alignment: CrossAxisAlignment.end),
              const SizedBox(height: 14),
              Expanded(child: _GifPanel(media: data.settings.media)),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _portrait(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Clock(now: now, alignment: CrossAxisAlignment.end),
        const SizedBox(height: 16),
        SizedBox(height: 250, child: _Rings(data: data, gpu: _gpu)),
        const SizedBox(height: 16),
        SizedBox(height: 80, child: _chart(context)),
        const SizedBox(height: 10),
        _caption(context),
        const SizedBox(height: 20),
        Expanded(child: _GifPanel(media: data.settings.media)),
      ],
    ),
  );
}

/// What one ring shows: a load percentage, its label and colour, and a temperature.
class _RingSpec {
  const _RingSpec(this.label, this.load, this.temp, this.tempLimits, this.color);

  final String label;
  final double? load;
  final double? temp;
  final Limits tempLimits;
  final Color color;
}

class _Rings extends StatelessWidget {
  const _Rings({required this.data, required this.gpu});

  final DashData data;

  /// Index of the GPU for the second ring; null shows memory instead.
  final int? gpu;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final s = data.snapshot;
    final th = data.thresholds;
    final gpu = (this.gpu != null && this.gpu! < s.gpus.length) ? s.gpus[this.gpu!] : null;
    final rings = [
      _RingSpec('CPU', s.cpu.loadPct, s.cpu.tempC, th.cpuTemp, t.accent),
      // No GPU: the second ring shows memory instead (it has no temperature).
      if (gpu != null)
        _RingSpec('GPU', gpu.loadPct, gpu.tempC, th.gpuTemp, t.accent2)
      else
        _RingSpec('RAM', s.memory.fraction == null ? null : s.memory.fraction! * 100, null, th.cpuTemp, t.accent2),
    ];
    return Row(
      children: [
        for (final r in rings)
          Expanded(
            child: _Ring(spec: r, unit: data.settings.tempUnit, showTemp: r.label != 'RAM'),
          ),
      ],
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.spec, required this.unit, required this.showTemp});

  final _RingSpec spec;
  final TempUnit unit;
  final bool showTemp;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final level = spec.tempLimits.levelOf(spec.temp);
    final tempColor = t.levels.of(level);
    return LayoutBuilder(
      builder: (context, c) {
        // Ring above, temperature below; the ring takes what the temperature leaves.
        final ring = math.min(c.maxWidth * 0.82, c.maxHeight - 64).clamp(60.0, 400.0);
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox.square(
              dimension: ring,
              child: AnimatedValue(
                value: spec.load,
                builder: (context, v) => CustomPaint(
                  painter: GlowRingPainter(
                    fraction: v == null ? 0 : (v / 100).clamp(0.0, 1.0),
                    color: spec.color,
                    track: t.track,
                    glow: t.glow,
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: v == null ? kDash : '${v.round()}'),
                              if (v != null)
                                TextSpan(
                                  text: '%',
                                  style: TextStyle(fontSize: ring * 0.11, fontWeight: FontWeight.w700),
                                ),
                            ],
                          ),
                          style: bigNumberStyle(context, size: ring * 0.3, color: t.text),
                        ),
                        Text(
                          spec.label,
                          style: smallStyle(
                            context,
                            size: ring * 0.07,
                            color: spec.color,
                            weight: FontWeight.w700,
                          ).copyWith(letterSpacing: ring * 0.02),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (showTemp) ...[
              const SizedBox(height: 14),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Semantics(
                  label:
                      '${spec.label} temperature ${formatTemp(spec.temp, unit)}'
                      '${level == Level.normal ? '' : ', ${level == Level.critical ? 'critical' : 'high'}'}',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      if (level != Level.normal) ...[LevelBadge(level: level, compact: true), const SizedBox(width: 6)],
                      Text(
                        spec.temp == null
                            ? kDash
                            : '${(unit == TempUnit.fahrenheit ? cToF(spec.temp!) : spec.temp!).round()}',
                        style: bigNumberStyle(context, size: 36, color: spec.temp == null ? t.textDim : tempColor),
                      ),
                      if (spec.temp != null)
                        Text(
                          unit == TempUnit.fahrenheit ? '°F' : '°C',
                          style: smallStyle(context, size: 14, color: tempColor, weight: FontWeight.w700),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// A 270° ring with round caps and a soft glow, no ticks.
class GlowRingPainter extends CustomPainter {
  GlowRingPainter({required this.fraction, required this.color, required this.track, this.glow = true});

  final double fraction;
  final Color color;
  final Color track;
  final bool glow;

  static const double start = math.pi * 0.75; // bottom left
  static const double sweep = math.pi * 1.5;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide * 0.085;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: (size.shortestSide - stroke) / 2 - 4);
    Paint p(Color c) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, start, sweep, false, p(track));
    if (fraction <= 0) return;
    final value = sweep * fraction;
    if (glow) {
      canvas.drawArc(
        rect,
        start,
        value,
        false,
        p(color.withValues(alpha: 0.45))..maskFilter = MaskFilter.blur(BlurStyle.normal, stroke * 0.6),
      );
    }
    canvas.drawArc(rect, start, value, false, p(color));
  }

  @override
  bool shouldRepaint(GlowRingPainter old) =>
      old.fraction != fraction || old.color != color || old.track != track || old.glow != glow;
}

/// What the Glance chart plots: temperatures when the PC reports any, otherwise load
/// (every PC reports load; many laptops and iGPUs have no temperature sensor).
class GlanceChartSpec {
  const GlanceChartSpec({
    required this.temps,
    required this.series,
    required this.lo,
    required this.hi,
    required this.threshold,
    required this.caption,
  });

  final bool temps;
  final List<(List<double?>, Color)> series;
  final double lo;
  final double hi;
  final double threshold;
  final String caption;

  /// [gpu]: index of the GPU to chart; null charts the CPU alone.
  static GlanceChartSpec of(DashData data, PulseTheme t, {int? gpu = 0}) {
    final n = data.samplesFor(60);
    final h = data.history;
    final hasGpu = gpu != null && gpu < data.snapshot.gpus.length;
    List<double?> last(String key) => h[key].last(n);
    final cpuT = last(Series.cpuTemp);
    final gpuT = hasGpu ? last(Series.gpuTemp(gpu)) : const <double?>[];
    final anyTemp = cpuT.any((v) => v != null) || gpuT.any((v) => v != null);
    final unit = data.settings.tempUnit;
    if (anyTemp) {
      return GlanceChartSpec(
        temps: true,
        series: [(cpuT, t.accent), if (hasGpu) (gpuT, t.accent2)],
        lo: 20,
        hi: kTempGaugeMaxC,
        threshold: data.thresholds.cpuTemp.warn,
        caption: 'Temperature, last 60 s  ·  dashed ${formatTemp(data.thresholds.cpuTemp.warn, unit)}',
      );
    }
    return GlanceChartSpec(
      temps: false,
      series: [(last(Series.cpuLoad), t.accent), if (hasGpu) (last(Series.gpuLoad(gpu)), t.accent2)],
      lo: 0,
      hi: 100,
      threshold: data.thresholds.load.warn,
      caption: 'Load, last 60 s  ·  dashed ${data.thresholds.load.warn.round()}%  ·  no temperature sensors',
    );
  }
}

class _Chart extends StatelessWidget {
  const _Chart({required this.spec, required this.capacity});

  final GlanceChartSpec spec;
  final int capacity;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: GlanceLinesPainter(
          series: spec.series,
          capacity: capacity,
          lo: spec.lo,
          hi: spec.hi,
          threshold: spec.threshold,
          dashColor: t.textDim.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

/// Thin lines (right-aligned, gaps for missing samples) over a dashed threshold line.
class GlanceLinesPainter extends CustomPainter {
  GlanceLinesPainter({
    required this.series,
    required this.capacity,
    required this.lo,
    required this.hi,
    required this.threshold,
    required this.dashColor,
  });

  final List<(List<double?>, Color)> series;
  final int capacity;
  final double lo;
  final double hi;
  final double threshold;
  final Color dashColor;

  @override
  void paint(Canvas canvas, Size size) {
    double y(double v) => size.height - ((v.clamp(lo, hi) - lo) / (hi - lo)) * size.height;

    final dash = Paint()
      ..color = dashColor
      ..strokeWidth = 1;
    final ty = y(threshold);
    for (double x = 0; x < size.width; x += 7) {
      canvas.drawLine(Offset(x, ty), Offset(math.min(x + 3, size.width), ty), dash);
    }

    final step = capacity > 1 ? size.width / (capacity - 1) : size.width;
    for (final (values, color) in series) {
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round;
      final path = Path();
      var drawing = false;
      final offset = capacity - values.length; // newest sample at the right edge
      for (var i = 0; i < values.length; i++) {
        final v = values[i];
        if (v == null) {
          drawing = false;
          continue;
        }
        final p = Offset((offset + i) * step, y(v));
        drawing ? path.lineTo(p.dx, p.dy) : path.moveTo(p.dx, p.dy);
        drawing = true;
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(GlanceLinesPainter old) => true; // the lists are new every sample
}

class _ChartCaption extends StatelessWidget {
  const _ChartCaption({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: smallStyle(context, size: 11.5));
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "14:32" (or "2:32" with a 12-hour phone setting) and "Thu 10 Dec".
String formatClock(DateTime t, {required bool use24h}) {
  final m = t.minute.toString().padLeft(2, '0');
  if (use24h) return '${t.hour.toString().padLeft(2, '0')}:$m';
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:$m';
}

String formatDate(DateTime t) => '${_weekdays[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}';

class _Clock extends StatefulWidget {
  const _Clock({this.now, this.alignment = CrossAxisAlignment.end});

  final DateTime? now;
  final CrossAxisAlignment alignment;

  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.now == null) _schedule();
  }

  /// Wake at the start of each minute.
  void _schedule() {
    final now = DateTime.now();
    _timer = Timer(Duration(seconds: 60 - now.second, milliseconds: -now.millisecond + 20), () {
      if (!mounted) return;
      setState(() {});
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final now = widget.now ?? DateTime.now();
    final use24h = MediaQuery.alwaysUse24HourFormatOf(context) || widget.now != null;
    final pm = !use24h && now.hour >= 12;
    return Column(
      crossAxisAlignment: widget.alignment,
      children: [
        // Shrinks (never grows) when the column is narrow, e.g. a 4:3 tablet.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                formatClock(now, use24h: use24h),
                style: bigNumberStyle(context, size: 64, color: t.text).copyWith(height: 1, letterSpacing: 1),
              ),
              if (!use24h) ...[
                const SizedBox(width: 6),
                Text(
                  pm ? 'PM' : 'AM',
                  style: smallStyle(context, size: 16, color: t.textDim, weight: FontWeight.w700),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(formatDate(now), style: smallStyle(context, size: 14, color: t.accent.withValues(alpha: 0.75))),
      ],
    );
  }
}

class _GifPanel extends StatelessWidget {
  const _GifPanel({required this.media});

  final MediaSettings media;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(t.id == ThemeId.retro ? 6 : 22),
        child: ColoredBox(
          color: t.card,
          child: MediaView(
            items: media.items,
            rotateMinutes: media.rotateMinutes,
            shuffle: media.shuffle,
            placeholder: Center(
              child: Text('Add a GIF in Media', textAlign: TextAlign.center, style: smallStyle(context, size: 15)),
            ),
          ),
        ),
      ),
    );
  }
}
