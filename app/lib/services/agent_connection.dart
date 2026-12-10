import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/agent_endpoint.dart';
import '../models/snapshot.dart';

enum LinkStatus { idle, connecting, connected, reconnecting, failed }

/// Why a connection stopped for good (no automatic retry).
enum LinkError { none, wrongPin, versionMismatch }

const int kWsCloseBadPin = 4401;

/// Reconnect delays from the PRD: 1, 2, 4, 8, then 15 s.
Duration backoffDelay(int attempt) {
  const steps = [1, 2, 4, 8, 15];
  return Duration(seconds: steps[attempt.clamp(0, steps.length - 1)]);
}

/// Data counts as stale after 3 s, or two intervals when the interval is longer.
Duration staleAfter(int intervalMs) =>
    Duration(milliseconds: intervalMs * 2 > 3000 ? intervalMs * 2 : 3000);

class LinkState {
  const LinkState({
    this.status = LinkStatus.idle,
    this.error = LinkError.none,
    this.pc,
    this.info,
    this.snapshot,
    this.lastMessageAt,
    this.latencyMs,
    this.retryAt,
    this.agentVersion,
  });

  final LinkStatus status;
  final LinkError error;
  final PairedPc? pc;
  final AgentInfo? info;
  final Snapshot? snapshot;
  final DateTime? lastMessageAt;
  final int? latencyMs;

  /// When the next reconnect attempt happens (while reconnecting).
  final DateTime? retryAt;

  /// The agent's contract version, set on a version mismatch.
  final int? agentVersion;

  bool isStale(DateTime now, int intervalMs) =>
      lastMessageAt == null || now.difference(lastMessageAt!) > staleAfter(intervalMs);

  LinkState copyWith({
    LinkStatus? status,
    LinkError? error,
    PairedPc? pc,
    AgentInfo? info,
    Snapshot? snapshot,
    DateTime? lastMessageAt,
    int? latencyMs,
    DateTime? retryAt,
    bool clearRetry = false,
    int? agentVersion,
  }) =>
      LinkState(
        status: status ?? this.status,
        error: error ?? this.error,
        pc: pc ?? this.pc,
        info: info ?? this.info,
        snapshot: snapshot ?? this.snapshot,
        lastMessageAt: lastMessageAt ?? this.lastMessageAt,
        latencyMs: latencyMs ?? this.latencyMs,
        retryAt: clearRetry ? null : (retryAt ?? this.retryAt),
        agentVersion: agentVersion ?? this.agentVersion,
      );
}

typedef ChannelFactory = WebSocketChannel Function(Uri uri);

/// A self-healing WebSocket link to one agent.
///
/// Reconnects with backoff after errors, Wi-Fi drops and PC sleep (a watchdog notices a
/// silent socket), stops for good on a wrong PIN or version mismatch, and measures
/// latency with pings.
class AgentConnection {
  AgentConnection({
    required this.pc,
    required this.onState,
    required this.onSnapshot,
    this.intervalMs = 1000,
    ChannelFactory? channelFactory,
    DateTime Function()? now,
  })  : _factory = channelFactory ?? WebSocketChannel.connect,
        _now = now ?? DateTime.now;

  final PairedPc pc;
  final void Function(LinkState) onState;
  final void Function(Snapshot) onSnapshot;
  final ChannelFactory _factory;
  final DateTime Function() _now;
  int intervalMs;

  static const _connectTimeout = Duration(seconds: 5);
  static const _pingEvery = Duration(seconds: 5);

  LinkState _state = const LinkState();
  LinkState get state => _state;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _retryTimer;
  Timer? _pingTimer;
  Timer? _watchdog;
  int _attempt = 0;
  int _generation = 0; // ignores events from sockets we've already abandoned
  bool _disposed = false;

  Uri get uri => Uri(
        scheme: 'ws',
        host: pc.host,
        port: pc.port,
        path: '/ws',
        queryParameters: pc.pin.isEmpty ? null : {'token': pc.pin},
      );

  void _emit(LinkState s) {
    _state = s;
    if (!_disposed) onState(s);
  }

  void start() {
    _emit(LinkState(status: LinkStatus.connecting, pc: pc));
    _watchdog = Timer.periodic(const Duration(seconds: 1), (_) => _checkSilence());
    _connect();
  }

  /// Reconnect now (app resumed, Wi-Fi back), unless the link is healthy or failed.
  void reconnectNow() {
    if (_disposed || _state.status == LinkStatus.failed) return;
    if (_state.status == LinkStatus.connected && !_state.isStale(_now(), intervalMs)) return;
    _attempt = 0;
    _drop();
    _connect();
  }

  void setInterval(int ms) {
    intervalMs = ms;
    _send({'type': 'set_interval', 'ms': ms});
  }

  Future<void> _connect() async {
    if (_disposed) return;
    _retryTimer?.cancel();
    final gen = ++_generation;
    _emit(_state.copyWith(
      status: _state.snapshot == null ? LinkStatus.connecting : LinkStatus.reconnecting,
      clearRetry: true,
    ));
    final WebSocketChannel ch;
    try {
      ch = _factory(uri);
      await ch.ready.timeout(_connectTimeout);
    } catch (_) {
      if (gen == _generation) _scheduleRetry();
      return;
    }
    if (gen != _generation || _disposed) {
      ch.sink.close();
      return;
    }
    _channel = ch;
    _sub = ch.stream.listen(
      (data) => _onMessage(gen, data),
      onDone: () => _onClosed(gen, ch.closeCode),
      onError: (_) => _onClosed(gen, null),
      cancelOnError: true,
    );
  }

  void _onMessage(int gen, dynamic data) {
    if (gen != _generation || data is! String) return;
    final Object? j;
    try {
      j = jsonDecode(data);
    } on FormatException catch (_) {
      return;
    }
    if (j is! Map) return;
    final msg = j.cast<String, dynamic>();
    final now = _now();
    switch (msg['type']) {
      case 'info':
        final info = AgentInfo.fromJson(msg);
        if (info.v != kSchemaVersion) return _fail(LinkError.versionMismatch, info.v);
        _attempt = 0;
        _emit(_state.copyWith(
          status: LinkStatus.connected,
          error: LinkError.none,
          info: info,
          lastMessageAt: now,
          clearRetry: true,
        ));
        if (info.intervalMs != intervalMs) setInterval(intervalMs);
        _ping();
        _pingTimer?.cancel();
        _pingTimer = Timer.periodic(_pingEvery, (_) => _ping());
      case 'stats':
        final snap = Snapshot.fromJson(msg);
        if (snap.v != kSchemaVersion) return _fail(LinkError.versionMismatch, snap.v);
        _attempt = 0;
        _emit(_state.copyWith(
          status: LinkStatus.connected,
          snapshot: snap,
          lastMessageAt: now,
          clearRetry: true,
        ));
        onSnapshot(snap);
      case 'pong':
        final t = msg['t'];
        if (t is num) {
          final ms = now.millisecondsSinceEpoch - t.toInt();
          if (ms >= 0 && ms < 60000) _emit(_state.copyWith(latencyMs: ms));
        }
    }
  }

  void _onClosed(int gen, int? code) {
    if (gen != _generation || _disposed) return;
    _pingTimer?.cancel();
    if (code == kWsCloseBadPin) return _fail(LinkError.wrongPin, null);
    _scheduleRetry();
  }

  void _checkSilence() {
    // A socket can stay "open" after the PC sleeps or Wi-Fi drops: if nothing arrives for
    // a while, start over.
    final last = _state.lastMessageAt;
    if (_state.status != LinkStatus.connected || last == null) return;
    final silentFor = _now().difference(last);
    final limit = staleAfter(intervalMs) * 3;
    if (silentFor > limit) {
      _drop();
      _scheduleRetry(immediately: true);
    }
  }

  void _scheduleRetry({bool immediately = false}) {
    if (_disposed) return;
    _drop();
    final delay = immediately ? Duration.zero : backoffDelay(_attempt);
    _attempt++;
    _emit(_state.copyWith(
      status: _state.snapshot == null && _state.info == null
          ? LinkStatus.connecting
          : LinkStatus.reconnecting,
      retryAt: _now().add(delay),
    ));
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, _connect);
  }

  void _fail(LinkError error, int? agentVersion) {
    _drop();
    _retryTimer?.cancel();
    _emit(_state.copyWith(
      status: LinkStatus.failed,
      error: error,
      agentVersion: agentVersion,
      clearRetry: true,
    ));
  }

  void _ping() => _send({'type': 'ping', 't': _now().millisecondsSinceEpoch});

  void _send(Map<String, dynamic> msg) {
    try {
      _channel?.sink.add(jsonEncode(msg));
    } catch (_) {}
  }

  void _drop() {
    _generation++;
    _pingTimer?.cancel();
    _sub?.cancel();
    _sub = null;
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }

  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _watchdog?.cancel();
    _drop();
  }
}
