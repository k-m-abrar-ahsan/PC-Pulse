import 'package:flutter/painting.dart';

enum Level { normal, warning, critical }

class Limits {
  const Limits(this.warn, this.crit);

  final double warn;
  final double crit;

  Level levelOf(double? value) {
    if (value == null) return Level.normal;
    if (value >= crit) return Level.critical;
    if (value >= warn) return Level.warning;
    return Level.normal;
  }

  Limits copyWith({double? warn, double? crit}) => Limits(warn ?? this.warn, crit ?? this.crit);

  List<double> toJson() => [warn, crit];

  static Limits fromJson(Object? j, Limits fallback) {
    if (j is List && j.length == 2 && j[0] is num && j[1] is num) {
      final w = (j[0] as num).toDouble();
      final c = (j[1] as num).toDouble();
      if (w <= c) return Limits(w, c);
    }
    return fallback;
  }
}

/// Default thresholds from the PRD, editable in Settings.
class Thresholds {
  const Thresholds({
    this.cpuTemp = const Limits(75, 90),
    this.gpuTemp = const Limits(75, 85),
    this.load = const Limits(80, 95),
    this.driveUsage = const Limits(85, 95),
    this.ssdTemp = const Limits(55, 70),
  });

  final Limits cpuTemp;
  final Limits gpuTemp;
  final Limits load;
  final Limits driveUsage;
  final Limits ssdTemp;

  Thresholds copyWith({
    Limits? cpuTemp,
    Limits? gpuTemp,
    Limits? load,
    Limits? driveUsage,
    Limits? ssdTemp,
  }) =>
      Thresholds(
        cpuTemp: cpuTemp ?? this.cpuTemp,
        gpuTemp: gpuTemp ?? this.gpuTemp,
        load: load ?? this.load,
        driveUsage: driveUsage ?? this.driveUsage,
        ssdTemp: ssdTemp ?? this.ssdTemp,
      );

  Map<String, dynamic> toJson() => {
        'cpu_temp': cpuTemp.toJson(),
        'gpu_temp': gpuTemp.toJson(),
        'load': load.toJson(),
        'drive_usage': driveUsage.toJson(),
        'ssd_temp': ssdTemp.toJson(),
      };

  factory Thresholds.fromJson(Map<String, dynamic> j) {
    const d = Thresholds();
    return Thresholds(
      cpuTemp: Limits.fromJson(j['cpu_temp'], d.cpuTemp),
      gpuTemp: Limits.fromJson(j['gpu_temp'], d.gpuTemp),
      load: Limits.fromJson(j['load'], d.load),
      driveUsage: Limits.fromJson(j['drive_usage'], d.driveUsage),
      ssdTemp: Limits.fromJson(j['ssd_temp'], d.ssdTemp),
    );
  }
}

/// Status colours for a theme: green, amber, red.
class LevelColors {
  const LevelColors({required this.ok, required this.warn, required this.crit});

  final Color ok;
  final Color warn;
  final Color crit;

  Color of(Level level) => switch (level) {
        Level.normal => ok,
        Level.warning => warn,
        Level.critical => crit,
      };

  /// A colour that slides green -> amber -> red as [value] crosses the threshold band.
  /// Below the warning level it stays green; between levels it blends.
  Color blend(double? value, Limits t) {
    if (value == null) return ok;
    final rampStart = t.warn - (t.crit - t.warn); // start easing in before the warning level
    if (value <= rampStart) return ok;
    if (value <= t.warn) {
      return Color.lerp(ok, warn, ((value - rampStart) / (t.warn - rampStart)).clamp(0.0, 1.0))!;
    }
    if (value < t.crit) {
      return Color.lerp(warn, crit, ((value - t.warn) / (t.crit - t.warn)).clamp(0.0, 1.0))!;
    }
    return crit;
  }
}
