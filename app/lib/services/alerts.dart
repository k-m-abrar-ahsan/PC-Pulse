import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:vibration/vibration.dart';

import '../models/snapshot.dart';
import '../state/thresholds.dart';
import '../util/format.dart';

class FiredAlert {
  const FiredAlert({required this.key, required this.title, required this.body});

  final String key;
  final String title;
  final String body;

  @override
  String toString() => 'FiredAlert($key: $body)';
}

class _Reading {
  const _Reading(this.key, this.label, this.value, this.threshold, this.display);

  final String key;
  final String label;
  final double? value;
  final Limits threshold;
  final String display;
}

/// Decides when to alert: a value must stay at or above its critical threshold for
/// [holdFor], and each alert then waits [cooldown] before it can fire again.
class AlertEvaluator {
  AlertEvaluator({
    this.holdFor = const Duration(seconds: 10),
    this.cooldown = const Duration(minutes: 5),
  });

  final Duration holdFor;
  final Duration cooldown;
  final Map<String, DateTime> _criticalSince = {};
  final Map<String, DateTime> _lastFired = {};

  void reset() {
    _criticalSince.clear();
    _lastFired.clear();
  }

  List<FiredAlert> update(Snapshot s, Thresholds t, TempUnit unit, DateTime now) {
    final fired = <FiredAlert>[];
    final seen = <String>{};
    for (final r in _readings(s, t, unit)) {
      seen.add(r.key);
      if (r.value == null || r.threshold.levelOf(r.value) != Level.critical) {
        _criticalSince.remove(r.key);
        continue;
      }
      final since = _criticalSince.putIfAbsent(r.key, () => now);
      if (now.difference(since) < holdFor) continue;
      final last = _lastFired[r.key];
      if (last != null && now.difference(last) < cooldown) continue;
      _lastFired[r.key] = now;
      fired.add(FiredAlert(
        key: r.key,
        title: '${r.label} critical',
        body: '${r.label} is ${r.display} (critical at ${_limit(r, unit)})',
      ));
    }
    _criticalSince.removeWhere((k, _) => !seen.contains(k));
    return fired;
  }

  static String _limit(_Reading r, TempUnit unit) =>
      r.key.contains('temp') ? formatTemp(r.threshold.crit, unit) : '${r.threshold.crit.round()}%';

  static Iterable<_Reading> _readings(Snapshot s, Thresholds t, TempUnit unit) sync* {
    yield _Reading('cpu.temp', 'CPU temperature', s.cpu.tempC, t.cpuTemp, formatTemp(s.cpu.tempC, unit));
    yield _Reading('cpu.load', 'CPU load', s.cpu.loadPct, t.load, formatPct(s.cpu.loadPct));
    for (var i = 0; i < s.gpus.length; i++) {
      final g = s.gpus[i];
      final name = s.gpus.length > 1 ? 'GPU ${i + 1}' : 'GPU';
      yield _Reading('gpu$i.temp', '$name temperature', g.tempC, t.gpuTemp, formatTemp(g.tempC, unit));
      yield _Reading('gpu$i.load', '$name load', g.loadPct, t.load, formatPct(g.loadPct));
    }
    for (final d in s.drives) {
      final pct = d.fraction == null ? null : d.fraction! * 100;
      yield _Reading('drive.${d.mount}', 'Drive ${d.mount}', pct, t.driveUsage, '${formatPct(pct)} full');
    }
    for (final d in s.disks) {
      yield _Reading('disk.${d.id}.temp', d.model ?? d.id, d.tempC, t.ssdTemp, formatTemp(d.tempC, unit));
    }
  }
}

/// Vibration and local notifications. Works only while the app is open (no background
/// service in v1).
class AlertService {
  final _notifications = FlutterLocalNotificationsPlugin();
  bool _initialised = false;
  int _nextId = 1;

  Future<void> init() async {
    if (_initialised) return;
    try {
      await _notifications.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          windows: WindowsInitializationSettings(
            appName: 'PC Pulse',
            appUserModelId: 'com.pcpulse.app',
            guid: '6d3b2a0e-5c8f-4d0b-9a61-3f1f7d2c9e41',
          ),
        ),
      );
      _initialised = true;
    } catch (e) {
      debugPrint('Notifications unavailable: $e');
    }
  }

  /// Asks for the Android 13+ notification permission. Returns whether it's granted.
  Future<bool> requestPermission() async {
    await init();
    if (!Platform.isAndroid) return true;
    final android = _notifications
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    return await android?.requestNotificationsPermission() ?? false;
  }

  Future<void> fire(FiredAlert alert, {required bool vibrate, required bool notify}) async {
    if (vibrate && Platform.isAndroid) {
      try {
        if (await Vibration.hasVibrator()) {
          await Vibration.vibrate(pattern: [0, 400, 200, 400]);
        }
      } catch (_) {}
    }
    if (notify) {
      await init();
      if (!_initialised) return;
      try {
        await _notifications.show(
          id: _nextId++,
          title: alert.title,
          body: alert.body,
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              'pcpulse_alerts',
              'Hardware alerts',
              channelDescription: 'A temperature, load or disk value stayed critical',
              importance: Importance.high,
              priority: Priority.high,
            ),
            windows: WindowsNotificationDetails(),
          ),
        );
      } catch (e) {
        debugPrint('Notification failed: $e');
      }
    }
  }
}
