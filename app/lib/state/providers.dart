import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/agent_endpoint.dart';
import '../models/snapshot.dart';
import '../services/agent_connection.dart';
import '../services/alerts.dart';
import 'app_settings.dart';
import 'history.dart';

/// Overridden in main() with the loaded instance.
final sharedPrefsProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('sharedPrefsProvider must be overridden'),
);

// --- settings -------------------------------------------------------------------------

class SettingsNotifier extends Notifier<AppSettings> {
  static const key = 'settings.v1';

  @override
  AppSettings build() {
    final raw = ref.watch(sharedPrefsProvider).getString(key);
    if (raw == null) return const AppSettings();
    try {
      return AppSettings.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
    } catch (_) {
      return const AppSettings();
    }
  }

  void update(AppSettings Function(AppSettings s) change) {
    state = change(state);
    ref.read(sharedPrefsProvider).setString(key, jsonEncode(state.toJson()));
  }

  void updateMedia(MediaSettings Function(MediaSettings m) change) =>
      update((s) => s.copyWith(media: change(s.media)));

  void updateDisplay(DisplaySettings Function(DisplaySettings d) change) =>
      update((s) => s.copyWith(display: change(s.display)));
}

/// Whether the dashboard is in display mode (full screen, chosen cards only).
class DisplayModeNotifier extends Notifier<bool> {
  @override
  bool build() => ref.read(settingsProvider).display.startOnLaunch;

  void enter() => state = true;

  void exit() => state = false;
}

final displayModeProvider = NotifierProvider<DisplayModeNotifier, bool>(DisplayModeNotifier.new);

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

// --- paired PCs -----------------------------------------------------------------------

class PairedPcsNotifier extends Notifier<List<PairedPc>> {
  static const key = 'paired.v1';
  static const lastKey = 'paired.last';

  SharedPreferences get _prefs => ref.read(sharedPrefsProvider);

  @override
  List<PairedPc> build() {
    final raw = ref.watch(sharedPrefsProvider).getString(key);
    if (raw == null) return const [];
    try {
      return [
        for (final e in jsonDecode(raw) as List)
          if (e is Map) PairedPc.fromJson(e.cast<String, dynamic>()),
      ];
    } catch (_) {
      return const [];
    }
  }

  void _save() => _prefs.setString(key, jsonEncode(state.map((p) => p.toJson()).toList()));

  PairedPc? get last {
    final id = _prefs.getString(lastKey);
    for (final p in state) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Adds or replaces (same host:port) and marks it as the last-used PC.
  void remember(PairedPc pc) {
    state = [pc, ...state.where((p) => p.id != pc.id)];
    _save();
    _prefs.setString(lastKey, pc.id);
  }

  void replace(String id, PairedPc pc) {
    state = [for (final p in state) p.id == id ? pc : p];
    _save();
    if (_prefs.getString(lastKey) == id) _prefs.setString(lastKey, pc.id);
  }

  void forget(String id) {
    state = state.where((p) => p.id != id).toList();
    _save();
    if (_prefs.getString(lastKey) == id) _prefs.remove(lastKey);
  }

  void clearLast() => _prefs.remove(lastKey);
}

final pairedPcsProvider = NotifierProvider<PairedPcsNotifier, List<PairedPc>>(PairedPcsNotifier.new);

// --- connection -----------------------------------------------------------------------

/// Builds the connection (overridable in tests).
final connectionFactoryProvider = Provider<
    AgentConnection Function(
      PairedPc pc,
      int intervalMs,
      void Function(LinkState) onState,
      void Function(Snapshot) onSnapshot,
    )>(
  (ref) => (pc, intervalMs, onState, onSnapshot) => AgentConnection(
        pc: pc,
        intervalMs: intervalMs,
        onState: onState,
        onSnapshot: onSnapshot,
      ),
);

final alertServiceProvider = Provider<AlertService>((ref) => AlertService());

class ConnectionController extends Notifier<LinkState> {
  AgentConnection? _conn;
  final History history = History();
  final AlertEvaluator _alerts = AlertEvaluator();

  @override
  LinkState build() {
    ref.onDispose(() => _conn?.dispose());
    ref.listen(settingsProvider.select((s) => s.intervalMs), (prev, next) {
      if (prev != next) _conn?.setInterval(next);
    });
    return const LinkState();
  }

  PairedPc? get pc => _conn?.pc;

  void connect(PairedPc pc) {
    _conn?.dispose();
    history.clear();
    _alerts.reset();
    final conn = ref.read(connectionFactoryProvider)(
      pc,
      ref.read(settingsProvider).intervalMs,
      (s) => state = s,
      _onSnapshot,
    );
    _conn = conn;
    conn.start();
  }

  void disconnect() {
    _conn?.dispose();
    _conn = null;
    history.clear();
    state = const LinkState();
  }

  void reconnectNow() => _conn?.reconnectNow();

  void _onSnapshot(Snapshot s) {
    history
      ..add(Series.cpuTemp, s.cpu.tempC)
      ..add(Series.cpuLoad, s.cpu.loadPct)
      ..add(Series.netUp, s.network.upBps)
      ..add(Series.netDown, s.network.downBps)
      ..add(Series.diskRead, s.totalReadBps)
      ..add(Series.diskWrite, s.totalWriteBps);
    for (var i = 0; i < s.gpus.length; i++) {
      history
        ..add(Series.gpuTemp(i), s.gpus[i].tempC)
        ..add(Series.gpuLoad(i), s.gpus[i].loadPct);
    }

    final settings = ref.read(settingsProvider);
    if (settings.alertsEnabled) {
      final fired = _alerts.update(s, settings.thresholds, settings.tempUnit, DateTime.now());
      for (final a in fired) {
        ref.read(alertServiceProvider).fire(a, vibrate: settings.alertVibrate, notify: settings.alertNotify);
      }
    }
  }
}

final connectionProvider = NotifierProvider<ConnectionController, LinkState>(ConnectionController.new);

/// Ticks twice a second so staleness can be re-evaluated.
final clockProvider = StreamProvider<DateTime>(
  (ref) => Stream.periodic(const Duration(milliseconds: 500), (_) => DateTime.now()),
);

/// True when the newest data is older than allowed (3 s at the default interval).
final isStaleProvider = Provider<bool>((ref) {
  ref.watch(clockProvider);
  final link = ref.watch(connectionProvider);
  final interval = ref.watch(settingsProvider.select((s) => s.intervalMs));
  return link.isStale(DateTime.now(), interval);
});

/// Seconds until the next reconnect attempt, for the "reconnecting in N s" banner.
final retryInProvider = Provider<int?>((ref) {
  ref.watch(clockProvider);
  final at = ref.watch(connectionProvider.select((s) => s.retryAt));
  if (at == null) return null;
  final s = at.difference(DateTime.now()).inMilliseconds / 1000;
  return s <= 0 ? 0 : s.ceil();
});
