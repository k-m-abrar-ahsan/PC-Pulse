import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/snapshot.dart';
import '../state/app_settings.dart';
import '../state/history.dart';
import '../state/thresholds.dart';
import '../theme/pulse_theme.dart';
import '../util/format.dart';
import 'dash_card.dart';
import 'gauges.dart';
import 'sparkline.dart';

Level maxLevel(Iterable<Level> levels) =>
    levels.fold(Level.normal, (a, b) => b.index > a.index ? b : a);

/// Gauge diameter that fits the card width.
double _gaugeSize(BoxConstraints c, {double max = 170}) => math.min(max, c.maxWidth);

/// Gauge shared by the CPU and GPU cards. [focus] picks the number in the centre
/// (temperature or load), and the arc follows it; the other one is listed with the card's
/// stats (see [_otherStat]). Without a temperature, load is the number either way.
class _LoadTempGauge extends StatelessWidget {
  const _LoadTempGauge({
    required this.load,
    required this.tempC,
    required this.tempThreshold,
    required this.data,
    required this.focus,
  });

  final double? load;
  final double? tempC;
  final Limits tempThreshold;
  final DashData data;
  final CardFocus focus;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final unit = data.settings.tempUnit;
    final tempLevel = tempThreshold.levelOf(tempC);
    final loadLevel = data.thresholds.load.levelOf(load);
    final small = smallStyle(context, size: 13);
    return LayoutBuilder(builder: (context, c) {
      final size = _gaugeSize(c);
      // With temperature as the big number, the arc shows it too (0–120 °C).
      final tempArc = tempC != null && focus == CardFocus.temp;
      return Center(
        child: RadialGauge(
          value: tempArc ? tempC : load,
          threshold: tempArc ? tempThreshold : data.thresholds.load,
          max: tempArc ? kTempGaugeMaxC : 100,
          size: size,
          stroke: size / 13,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (tempC != null && focus == CardFocus.temp) ...[
              AnimatedValue(
                value: convertTemp(tempC!, unit),
                builder: (context, v) => FittedBox(
                  child: Text('${v!.round()}${tempSymbol(unit)}',
                      style: bigNumberStyle(context, size: size / 4.6, color: t.levels.blend(tempC, tempThreshold))),
                ),
              ),
              if (tempLevel != Level.normal) LevelBadge(level: tempLevel, compact: true) else Text('temp', style: small),
            ] else ...[
              AnimatedValue(
                value: load,
                builder: (context, v) => FittedBox(
                  child: Text(v == null ? kDash : '${v.round()}%',
                      style: bigNumberStyle(context, size: size / 4.6, color: t.levels.blend(load, data.thresholds.load))),
                ),
              ),
              if (loadLevel != Level.normal) LevelBadge(level: loadLevel, compact: true) else Text('load', style: small),
            ],
          ]),
        ),
      );
    });
  }
}

/// The number the gauge doesn't show, for the card's stats: load when the gauge shows the
/// temperature, else the temperature (nothing when there is none).
Widget? _otherStat(BuildContext context, DashData data, double? load, double? tempC, Limits tempLimits, CardFocus focus) {
  final t = PulseTheme.of(context);
  if (tempC != null && focus == CardFocus.temp) {
    return StatPair(label: 'Load', value: formatPct(load), valueColor: t.levels.blend(load, data.thresholds.load));
  }
  if (tempC == null) return null;
  return StatPair(
    label: 'Temp',
    value: formatTemp(tempC, data.settings.tempUnit),
    valueColor: t.levels.blend(tempC, tempLimits),
  );
}

class CpuCard extends StatelessWidget {
  const CpuCard({super.key, required this.data, this.focus});

  final DashData data;

  /// The gauge's big number; null uses the dashboard's setting.
  final CardFocus? focus;

  @override
  Widget build(BuildContext context) {
    final cpu = data.snapshot.cpu;
    final th = data.thresholds;
    final level = maxLevel([th.load.levelOf(cpu.loadPct), th.cpuTemp.levelOf(cpu.tempC)]);
    final f = focus ?? data.settings.focus[CardId.cpu] ?? CardFocus.temp;
    return DashCard(
      title: 'CPU',
      icon: Icons.memory_rounded,
      level: level,
      stale: data.stale,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _LoadTempGauge(
          load: cpu.loadPct,
          tempC: cpu.tempC,
          tempThreshold: th.cpuTemp,
          data: data,
          focus: f,
        ),
        if (cpu.tempC == null)
          Center(
            child: UnavailableHint(
              text: 'Temperature unavailable',
              onTap: () => data.onShowWarnings?.call(context),
            ),
          )
        else if (data.snapshot.has('cpu_temp_approx'))
          // Without the PawnIO driver the agent falls back to a motherboard (ACPI) sensor.
          Center(
            child: UnavailableHint(
              text: 'Approximate temperature',
              onTap: () => data.onShowWarnings?.call(context),
            ),
          ),
        const SizedBox(height: 10),
        Wrap(spacing: 18, runSpacing: 8, children: [
          ?_otherStat(context, data, cpu.loadPct, cpu.tempC, th.cpuTemp, f),
          StatPair(label: 'Clock', value: formatMhz(cpu.clockMhz)),
          StatPair(label: 'Power', value: formatWatts(cpu.powerW)),
        ]),
        if (cpu.perCoreLoadPct != null && cpu.perCoreLoadPct!.isNotEmpty) ...[
          const SizedBox(height: 12),
          CoreBars(loads: cpu.perCoreLoadPct!, threshold: th.load),
        ],
        if (cpu.name != null) ...[
          const SizedBox(height: 8),
          Text(cpu.name!, maxLines: 1, overflow: TextOverflow.ellipsis, style: smallStyle(context, size: 11.5)),
        ],
      ]),
    );
  }
}

class GpuCard extends StatelessWidget {
  const GpuCard({super.key, required this.data, required this.index, this.focus});

  final DashData data;
  final int index;

  /// The gauge's big number; null uses the dashboard's setting.
  final CardFocus? focus;

  @override
  Widget build(BuildContext context) {
    final gpus = data.snapshot.gpus;
    if (index >= gpus.length) return const SizedBox.shrink();
    final g = gpus[index];
    final th = data.thresholds;
    final unit = data.settings.tempUnit;
    final level = maxLevel([th.load.levelOf(g.loadPct), th.gpuTemp.levelOf(g.tempC)]);
    final f = focus ?? data.settings.focus[CardId.gpu] ?? CardFocus.temp;
    final fan = [
      if (g.fanRpm != null) '${g.fanRpm} RPM',
      if (g.fanPct != null) '${g.fanPct}%',
    ].join(' · ');
    return DashCard(
      title: gpus.length > 1 ? 'GPU ${index + 1}' : 'GPU',
      icon: Icons.videogame_asset_rounded,
      level: level,
      stale: data.stale,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _LoadTempGauge(
          load: g.loadPct,
          tempC: g.tempC,
          tempThreshold: th.gpuTemp,
          data: data,
          focus: f,
        ),
        if (g.tempC == null)
          Center(
            child: UnavailableHint(
              text: 'Temperature unavailable',
              onTap: () => data.onShowWarnings?.call(context),
            ),
          ),
        const SizedBox(height: 10),
        Row(children: [
          Text('VRAM', style: smallStyle(context, size: 10.5).copyWith(letterSpacing: 1)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              g.vramTotalMb == null
                  ? kDash
                  : '${formatBytes((g.vramUsedMb ?? 0) * 1048576)} / ${formatBytes(g.vramTotalMb! * 1048576)}',
              textAlign: TextAlign.end,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: smallStyle(context, size: 12),
            ),
          ),
        ]),
        const SizedBox(height: 4),
        Meter(fraction: g.vramFraction, threshold: th.load),
        const SizedBox(height: 10),
        Wrap(spacing: 18, runSpacing: 8, children: [
          ?_otherStat(context, data, g.loadPct, g.tempC, th.gpuTemp, f),
          StatPair(label: 'Power', value: formatWatts(g.powerW)),
          StatPair(label: 'Hotspot', value: formatTemp(g.hotspotC, unit)),
          StatPair(label: 'Fan', value: fan.isEmpty ? kDash : fan),
          StatPair(label: 'Clock', value: formatMhz(g.clockMhz)),
        ]),
        if (g.name != null) ...[
          const SizedBox(height: 8),
          Text(g.name!, maxLines: 1, overflow: TextOverflow.ellipsis, style: smallStyle(context, size: 11.5)),
        ],
      ]),
    );
  }
}

class TempHistoryCard extends StatelessWidget {
  const TempHistoryCard({super.key, required this.data, this.onToggleRange});

  final DashData data;
  final VoidCallback? onToggleRange;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final s = data.snapshot;
    final long = data.settings.tempHistoryLong;
    final n = data.samplesFor(long ? 300 : 60);
    final unit = data.settings.tempUnit;
    final cpuHist = data.history[Series.cpuTemp].last(n);
    final series = <SparkSeries>[SparkSeries(cpuHist, t.accent)];
    final legends = <Widget>[
      _Legend(color: t.accent, label: 'CPU', value: formatTemp(s.cpu.tempC, unit)),
    ];
    final gpuColors = [t.accent2, t.levels.warn, t.levels.ok];
    for (var i = 0; i < s.gpus.length; i++) {
      final c = gpuColors[i % gpuColors.length];
      series.add(SparkSeries(data.history[Series.gpuTemp(i)].last(n), c));
      legends.add(_Legend(color: c, label: s.gpus.length > 1 ? 'GPU ${i + 1}' : 'GPU', value: formatTemp(s.gpus[i].tempC, unit)));
    }
    final noTemps = s.cpu.tempC == null && s.gpus.every((g) => g.tempC == null);
    return DashCard(
      title: 'Temperature',
      icon: Icons.thermostat_rounded,
      stale: data.stale,
      trailing: _RangeToggle(long: long, onTap: onToggleRange),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 16, runSpacing: 6, children: legends),
        const SizedBox(height: 10),
        Sparkline(series: series, capacity: n, height: 80, minY: 20, maxY: kTempGaugeMaxC),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(
            child: Text(long ? '5 min ago' : '60 s ago',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: smallStyle(context, size: 10.5)),
          ),
          Flexible(
            child: Text('${formatTemp(20, unit)} – ${formatTemp(kTempGaugeMaxC, unit)}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: smallStyle(context, size: 10.5)),
          ),
        ]),
        if (noTemps)
          UnavailableHint(text: 'No temperature sensors reported', onTap: () => data.onShowWarnings?.call(context)),
      ]),
    );
  }
}

/// CPU and GPU load over the last 60 s or 5 min, like [TempHistoryCard].
class LoadHistoryCard extends StatelessWidget {
  const LoadHistoryCard({super.key, required this.data, this.onToggleRange});

  final DashData data;
  final VoidCallback? onToggleRange;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final s = data.snapshot;
    final long = data.settings.loadHistoryLong;
    final n = data.samplesFor(long ? 300 : 60);
    final series = <SparkSeries>[SparkSeries(data.history[Series.cpuLoad].last(n), t.accent)];
    final legends = <Widget>[
      _Legend(color: t.accent, label: 'CPU', value: formatPct(s.cpu.loadPct)),
    ];
    final gpuColors = [t.accent2, t.levels.warn, t.levels.ok];
    for (var i = 0; i < s.gpus.length; i++) {
      final c = gpuColors[i % gpuColors.length];
      series.add(SparkSeries(data.history[Series.gpuLoad(i)].last(n), c));
      legends.add(_Legend(color: c, label: s.gpus.length > 1 ? 'GPU ${i + 1}' : 'GPU', value: formatPct(s.gpus[i].loadPct)));
    }
    return DashCard(
      title: 'Load',
      icon: Icons.show_chart_rounded,
      stale: data.stale,
      trailing: _RangeToggle(long: long, onTap: onToggleRange),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 16, runSpacing: 6, children: legends),
        const SizedBox(height: 10),
        Sparkline(series: series, capacity: n, height: 80, minY: 0, maxY: 100),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(
            child: Text(long ? '5 min ago' : '60 s ago',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: smallStyle(context, size: 10.5)),
          ),
          Flexible(
            child: Text('0 – 100%', maxLines: 1, overflow: TextOverflow.ellipsis, style: smallStyle(context, size: 10.5)),
          ),
        ]),
      ]),
    );
  }
}

class _RangeToggle extends StatelessWidget {
  const _RangeToggle({required this.long, this.onTap});

  final bool long;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: t.cardBorder)),
        child: Text(long ? '5 MIN' : '60 S', style: smallStyle(context, size: 11, color: t.accent, weight: FontWeight.w700)),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label, required this.value});

  final Color color;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 3, color: color),
        const SizedBox(width: 6),
        Text('$label ', style: smallStyle(context)),
        Text(value, style: smallStyle(context, color: PulseTheme.of(context).text, weight: FontWeight.w700, size: 14)),
      ]);
}

class MemoryCard extends StatelessWidget {
  const MemoryCard({super.key, required this.data});

  final DashData data;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final m = data.snapshot.memory;
    final pct = m.fraction == null ? null : m.fraction! * 100;
    final th = data.thresholds.load;
    return DashCard(
      title: 'Memory',
      icon: Icons.developer_board_rounded,
      level: th.levelOf(pct),
      stale: data.stale,
      child: Column(children: [
        LayoutBuilder(builder: (context, c) {
          final size = _gaugeSize(c); // same size as the CPU and GPU gauges, so they line up
          return RadialGauge(
            value: pct,
            threshold: th,
            size: size,
            stroke: size / 13,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedValue(
                value: pct,
                builder: (context, v) => FittedBox(
                  child: Text(v == null ? kDash : '${v.round()}%',
                      style: bigNumberStyle(context, size: size / 4.4, color: t.levels.blend(pct, th))),
                ),
              ),
              Text('used', style: smallStyle(context)),
            ]),
          );
        }),
        const SizedBox(height: 8),
        Text('${formatBytes(m.usedBytes)} / ${formatBytes(m.totalBytes)}',
            style: smallStyle(context, color: t.text, size: 15, weight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text('Swap ${formatBytes(m.swapUsedBytes)} / ${formatBytes(m.swapTotalBytes)}', style: smallStyle(context, size: 11.5)),
      ]),
    );
  }
}

class StorageCard extends StatelessWidget {
  const StorageCard({super.key, required this.data});

  final DashData data;

  @override
  Widget build(BuildContext context) {
    final s = data.snapshot;
    final th = data.thresholds;
    final levels = <Level>[
      for (final d in s.drives) th.driveUsage.levelOf(d.fraction == null ? null : d.fraction! * 100),
      for (final d in s.disks) th.ssdTemp.levelOf(d.tempC),
    ];
    final health = s.disks.any((d) => d.lifePct != null || d.tempC != null);
    return DashCard(
      title: 'Storage',
      icon: Icons.storage_rounded,
      level: maxLevel(levels),
      stale: data.stale,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (s.drives.isEmpty) Text(kDash, style: smallStyle(context)),
        for (final d in s.drives) ...[
          _DriveRow(drive: d, disk: s.diskFor(d), data: data),
          const SizedBox(height: 12),
        ],
        if (!health && s.drives.isNotEmpty)
          UnavailableHint(text: 'SSD health unavailable', onTap: () => data.onShowWarnings?.call(context)),
      ]),
    );
  }
}

class _DriveRow extends StatelessWidget {
  const _DriveRow({required this.drive, required this.disk, required this.data});

  final Drive drive;
  final Disk? disk;
  final DashData data;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final pct = drive.fraction == null ? null : drive.fraction! * 100;
    final th = data.thresholds;
    final usageLevel = th.driveUsage.levelOf(pct);
    final tempLevel = th.ssdTemp.levelOf(disk?.tempC);
    final name = [drive.mount.replaceAll('\\', ''), if (drive.label != null) drive.label].join('  ');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
          child: Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: smallStyle(context, color: t.text, size: 14, weight: FontWeight.w600)),
        ),
        if (usageLevel != Level.normal) LevelBadge(level: usageLevel, compact: true),
        const SizedBox(width: 4),
        Text(formatPct(pct), style: smallStyle(context, color: t.levels.blend(pct, th.driveUsage), size: 14, weight: FontWeight.w700)),
      ]),
      const SizedBox(height: 5),
      Meter(fraction: drive.fraction, threshold: th.driveUsage, height: 7),
      const SizedBox(height: 4),
      Wrap(spacing: 12, runSpacing: 2, children: [
        Text('${formatBytes(drive.freeBytes)} free of ${formatBytes(drive.totalBytes)}', style: smallStyle(context, size: 11.5)),
        if (disk?.tempC != null)
          Row(mainAxisSize: MainAxisSize.min, children: [
            if (tempLevel != Level.normal) LevelBadge(level: tempLevel, compact: true),
            Text(formatTemp(disk!.tempC, data.settings.tempUnit),
                style: smallStyle(context, size: 11.5, color: t.levels.blend(disk!.tempC, th.ssdTemp), weight: FontWeight.w700)),
          ]),
        if (disk?.lifePct != null)
          Text('Life ${disk!.lifePct}%',
              style: smallStyle(context, size: 11.5, color: disk!.lifePct! < 10 ? t.levels.crit : null)),
      ]),
    ]);
  }
}

/// Two big rates with sparklines; shared by the network and disk activity cards.
class _RateCard extends StatelessWidget {
  const _RateCard({
    required this.title,
    required this.icon,
    required this.data,
    required this.a,
    required this.b,
    this.footer,
  });

  final Widget? footer;

  final String title;
  final IconData icon;
  final DashData data;
  final (String label, IconData icon, double? value, String series) a;
  final (String label, IconData icon, double? value, String series) b;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final n = data.samplesFor(60);
    final unit = data.settings.rateUnit;
    Widget rate((String, IconData, double?, String) r, Color c) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(r.$2, size: 14, color: c),
              const SizedBox(width: 4),
              Flexible(
                child: Text(r.$1.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: smallStyle(context, size: 10.5).copyWith(letterSpacing: 1)),
              ),
            ]),
            const SizedBox(height: 4),
            AnimatedValue(
              value: r.$3,
              builder: (context, v) => FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(formatRate(v, unit), style: bigNumberStyle(context, size: 28, color: c)),
              ),
            ),
          ]),
        );
    return DashCard(
      title: title,
      icon: icon,
      stale: data.stale,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [rate(a, t.accent), const SizedBox(width: 12), rate(b, t.accent2)]),
        const SizedBox(height: 10),
        Sparkline(
          series: [
            SparkSeries(data.history[a.$4].last(n), t.accent),
            SparkSeries(data.history[b.$4].last(n), t.accent2),
          ],
          capacity: n,
          height: 56,
        ),
        if (footer != null) ...[const SizedBox(height: 8), footer!],
      ]),
    );
  }
}

class NetworkCard extends StatelessWidget {
  const NetworkCard({super.key, required this.data});

  final DashData data;

  @override
  Widget build(BuildContext context) {
    final net = data.snapshot.network;
    final unit = data.settings.rateUnit;
    return _RateCard(
      title: 'Network',
      icon: Icons.wifi_rounded,
      data: data,
      a: ('Down', Icons.south_rounded, net.downBps, Series.netDown),
      b: ('Up', Icons.north_rounded, net.upBps, Series.netUp),
      footer: net.adapters.length < 2
          ? null
          : Text(
              net.adapters
                  .map((a) => '${a.name}  ↓ ${formatRate(a.downBps, unit)}  ↑ ${formatRate(a.upBps, unit)}')
                  .join('\n'),
              style: smallStyle(context, size: 11),
            ),
    );
  }
}

class DiskActivityCard extends StatelessWidget {
  const DiskActivityCard({super.key, required this.data});

  final DashData data;

  @override
  Widget build(BuildContext context) {
    final s = data.snapshot;
    return _RateCard(
      title: 'Disk activity',
      icon: Icons.sync_alt_rounded,
      data: data,
      a: ('Read', Icons.download_rounded, s.totalReadBps, Series.diskRead),
      b: ('Write', Icons.upload_rounded, s.totalWriteBps, Series.diskWrite),
    );
  }
}

class FansCard extends StatelessWidget {
  const FansCard({super.key, required this.data});

  final DashData data;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final fans = data.snapshot.fans;
    final maxRpm = fans.fold<int>(0, (m, f) => math.max(m, f.rpm ?? 0));
    return DashCard(
      title: 'Fans',
      icon: Icons.toys_rounded,
      stale: data.stale,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final f in fans) ...[
          Row(children: [
            Expanded(
              child: Text(f.name ?? 'Fan', maxLines: 1, overflow: TextOverflow.ellipsis, style: smallStyle(context, color: t.text, size: 13.5)),
            ),
            AnimatedValue(
              value: f.rpm?.toDouble(),
              builder: (context, v) => Text(v == null ? kDash : '${v.round()} RPM',
                  style: smallStyle(context, color: t.text, size: 14, weight: FontWeight.w700)),
            ),
          ]),
          const SizedBox(height: 4),
          Meter(fraction: maxRpm == 0 || f.rpm == null ? null : f.rpm! / math.max(maxRpm, 2000), height: 5),
          const SizedBox(height: 10),
        ],
      ]),
    );
  }
}
