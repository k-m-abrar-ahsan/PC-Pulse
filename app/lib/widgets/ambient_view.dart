import 'package:flutter/material.dart';

import '../models/snapshot.dart';
import '../state/app_settings.dart';
import '../state/thresholds.dart';
import '../theme/pulse_theme.dart';
import '../util/format.dart';
import 'dash_card.dart';
import 'gauges.dart';
import 'media_view.dart';

/// Media fills the screen, with a compact CPU/GPU strip along the bottom edge.
/// Tap anywhere to leave.
class AmbientView extends StatelessWidget {
  const AmbientView({
    super.key,
    required this.snapshot,
    required this.settings,
    required this.stale,
    required this.onExit,
  });

  final Snapshot? snapshot;
  final AppSettings settings;
  final bool stale;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final m = settings.media;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onExit,
      child: ColoredBox(
        color: Colors.black,
        child: Stack(fit: StackFit.expand, children: [
          MediaView(
            items: m.items,
            rotateMinutes: m.rotateMinutes,
            shuffle: m.shuffle,
            placeholder: Center(
              child: Text('Add a GIF or image in Media', style: smallStyle(context, size: 16)),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              top: false,
              child: AnimatedOpacity(
                opacity: stale ? 0.5 : 1,
                duration: const Duration(milliseconds: 300),
                child: _StatsStrip(snapshot: snapshot, settings: settings),
              ),
            ),
          ),
          // Dimming (applied on top of everything, like lowering the brightness).
          if (m.ambientDim > 0)
            IgnorePointer(child: ColoredBox(color: Colors.black.withValues(alpha: m.ambientDim))),
          if (t.scanlines) const IgnorePointer(child: Scanlines()),
        ]),
      ),
    );
  }
}

class _StatsStrip extends StatelessWidget {
  const _StatsStrip({required this.snapshot, required this.settings});

  final Snapshot? snapshot;
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final s = snapshot;
    final th = settings.thresholds;
    final gpu = (s?.gpus.isNotEmpty ?? false) ? s!.gpus.first : null;
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceEvenly,
        spacing: 28,
        runSpacing: 8,
        children: [
          _Stat(label: 'CPU', load: s?.cpu.loadPct, tempC: s?.cpu.tempC, tempTh: th.cpuTemp, loadTh: th.load, unit: settings.tempUnit),
          if (gpu != null)
            _Stat(label: 'GPU', load: gpu.loadPct, tempC: gpu.tempC, tempTh: th.gpuTemp, loadTh: th.load, unit: settings.tempUnit),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.label,
    required this.load,
    required this.tempC,
    required this.tempTh,
    required this.loadTh,
    required this.unit,
  });

  final String label;
  final double? load;
  final double? tempC;
  final Limits tempTh;
  final Limits loadTh;
  final TempUnit unit;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final level = tempTh.levelOf(tempC).index > loadTh.levelOf(load).index ? tempTh.levelOf(tempC) : loadTh.levelOf(load);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: smallStyle(context, size: 14, color: t.accent, weight: FontWeight.w800)),
      const SizedBox(width: 10),
      AnimatedValue(
        value: load,
        builder: (context, v) => Text(v == null ? kDash : '${v.round()}%',
            style: bigNumberStyle(context, size: 28, color: t.levels.blend(load, loadTh))),
      ),
      const SizedBox(width: 10),
      Text(formatTemp(tempC, unit), style: bigNumberStyle(context, size: 28, color: t.levels.blend(tempC, tempTh))),
      if (level != Level.normal) ...[const SizedBox(width: 6), LevelBadge(level: level, compact: true)],
    ]);
  }
}

/// Retro Terminal CRT scanlines.
class Scanlines extends StatelessWidget {
  const Scanlines({super.key});

  @override
  Widget build(BuildContext context) => RepaintBoundary(child: CustomPaint(painter: _ScanlinePainter(), size: Size.infinite));
}

class _ScanlinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Colors.black.withValues(alpha: 0.22);
    for (var y = 0.0; y < size.height; y += 3) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 1), p);
    }
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: [Colors.transparent, Colors.black.withValues(alpha: 0.35)],
          stops: const [0.65, 1],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_ScanlinePainter old) => false;
}
