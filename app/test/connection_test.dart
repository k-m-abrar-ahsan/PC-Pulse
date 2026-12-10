import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pcpulse/models/agent_endpoint.dart';
import 'package:pcpulse/services/agent_api.dart';
import 'package:pcpulse/services/agent_connection.dart';

import 'fixtures.dart';

/// A tiny stand-in for the agent: /api/health, /api/info and /ws with a PIN.
class FakeAgent {
  FakeAgent({this.pin = '123456', this.version = 1});

  final String pin;
  int version;
  late HttpServer server;
  final sockets = <WebSocket>[];
  final received = <Map<String, dynamic>>[];
  int connections = 0;

  int get port => server.port;

  Future<void> start([int port = 0]) async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest req) async {
    final ok = req.uri.queryParameters['token'] == pin;
    switch (req.uri.path) {
      case '/api/health':
        _json(req, 200, {'ok': true, 'v': version});
      case '/api/info':
        if (!ok) return _json(req, 401, {'error': 'invalid_pin'});
        _json(req, 200, {'type': 'info', 'v': version, 'name': 'GAMING-PC', 'pin': true});
      case '/ws':
        final ws = await WebSocketTransformer.upgrade(req);
        if (!ok) {
          await ws.close(4401, 'invalid pin');
          return;
        }
        connections++;
        sockets.add(ws);
        ws.add(jsonEncode({'type': 'info', 'v': version, 'name': 'GAMING-PC', 'interval_ms': 1000}));
        ws.add(jsonEncode({...fullSnapshotJson(), 'v': version}));
        ws.listen((data) {
          final msg = (jsonDecode(data as String) as Map).cast<String, dynamic>();
          received.add(msg);
          if (msg['type'] == 'ping') ws.add(jsonEncode({'type': 'pong', 't': msg['t']}));
        });
      default:
        _json(req, 404, {});
    }
  }

  void _json(HttpRequest req, int status, Object body) {
    req.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body))
      ..close();
  }

  void push() {
    for (final ws in sockets) {
      ws.add(jsonEncode(fullSnapshotJson(cpuTemp: 70)));
    }
  }

  Future<void> stop() async {
    for (final ws in sockets) {
      await ws.close();
    }
    sockets.clear();
    await server.close(force: true);
  }
}

Future<LinkState> waitFor(List<LinkState> states, bool Function(LinkState) test, {int seconds = 10}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(deadline)) {
    for (final s in states.reversed) {
      if (test(s)) return s;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  throw TimeoutException('state not reached; last: ${states.isEmpty ? null : states.last.status}');
}

void main() {
  late FakeAgent agent;

  setUp(() async {
    agent = FakeAgent();
    await agent.start();
  });

  tearDown(() => agent.stop());

  AgentConnection connect(List<LinkState> states, {String pin = '123456', List<Object>? snaps, int intervalMs = 1000}) {
    final c = AgentConnection(
      pc: PairedPc(name: 'X', host: '127.0.0.1', port: agent.port, pin: pin),
      intervalMs: intervalMs,
      onState: states.add,
      onSnapshot: (s) => snaps?.add(s),
    );
    c.start();
    return c;
  }

  test('receives info, stats and pushed updates; measures latency; sends set_interval', () async {
    final states = <LinkState>[];
    final snaps = <Object>[];
    final c = connect(states, snaps: snaps, intervalMs: 500);
    final s = await waitFor(states, (s) => s.status == LinkStatus.connected && s.snapshot != null);
    expect(s.info!.name, 'GAMING-PC');
    expect(s.snapshot!.cpu.tempC, 61.2);
    agent.push();
    await waitFor(states, (s) => s.snapshot?.cpu.tempC == 70);
    expect(snaps.length, greaterThanOrEqualTo(2));
    await waitFor(states, (s) => s.latencyMs != null);
    expect(agent.received.where((m) => m['type'] == 'set_interval').single['ms'], 500);
    c.dispose();
  });

  test('wrong PIN stops with an error and no retries', () async {
    final states = <LinkState>[];
    final c = connect(states, pin: '000000');
    final s = await waitFor(states, (s) => s.status == LinkStatus.failed);
    expect(s.error, LinkError.wrongPin);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(states.last.status, LinkStatus.failed);
    expect(agent.connections, 0);
    c.dispose();
  });

  test('version mismatch stops with an error', () async {
    agent.version = 2;
    final states = <LinkState>[];
    final c = connect(states);
    final s = await waitFor(states, (s) => s.status == LinkStatus.failed);
    expect(s.error, LinkError.versionMismatch);
    expect(s.agentVersion, 2);
    c.dispose();
  });

  test('reconnects after the agent goes away and comes back', () async {
    final states = <LinkState>[];
    final c = connect(states);
    await waitFor(states, (s) => s.status == LinkStatus.connected && s.snapshot != null);
    final port = agent.port;
    await agent.stop();
    final r = await waitFor(states, (s) => s.status == LinkStatus.reconnecting);
    expect(r.retryAt, isNotNull);
    agent = FakeAgent();
    await agent.start(port);
    // Backoff is 1 s then 2 s, so it is back within a few seconds.
    await waitFor(states, (s) => s.status == LinkStatus.connected && agent.connections == 1, seconds: 8);
    c.dispose();
  });

  // Against the real Python agent: set PCPULSE_AGENT=host:port:pin, e.g. after
  // `python -m pcpulse_agent --demo --no-tray`. Skipped otherwise.
  final real = Platform.environment['PCPULSE_AGENT'];
  test('real agent: probe, stream and parse', () async {
    final parts = real!.split(':');
    final pc = PairedPc(name: 'real', host: parts[0], port: int.parse(parts[1]), pin: parts[2]);
    final probe = await AgentApi().probe(pc.host, pc.port, pc.pin);
    expect(probe.outcome, ProbeOutcome.ok);
    final states = <LinkState>[];
    final c = AgentConnection(pc: pc, onState: states.add, onSnapshot: (_) {})..start();
    final first = await waitFor(states, (s) => s.snapshot != null);
    final ts = first.snapshot!.ts;
    final later = await waitFor(states, (s) => (s.snapshot?.ts ?? 0) > ts, seconds: 5);
    final s = later.snapshot!;
    expect(s.cpu.loadPct, isNotNull);
    expect(s.memory.totalBytes, greaterThan(0));
    expect(s.drives, isNotEmpty);
    expect(later.info!.v, 1);
    c.dispose();
  }, skip: real == null ? 'set PCPULSE_AGENT=host:port:pin to run' : false);

  group('pairing probe', () {
    test('ok, wrong PIN, not found, version mismatch', () async {
      final api = AgentApi(timeout: const Duration(seconds: 2));
      final ok = await api.probe('127.0.0.1', agent.port, '123456');
      expect(ok.outcome, ProbeOutcome.ok);
      expect(ok.info!.name, 'GAMING-PC');
      expect((await api.probe('127.0.0.1', agent.port, '999999')).outcome, ProbeOutcome.wrongPin);
      agent.version = 3;
      final mismatch = await api.probe('127.0.0.1', agent.port, '123456');
      expect(mismatch.outcome, ProbeOutcome.versionMismatch);
      expect(mismatch.agentVersion, 3);
      // A port nobody listens on.
      final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final freePort = free.port;
      await free.close();
      expect((await api.probe('127.0.0.1', freePort, '1')).outcome, ProbeOutcome.notFound);
    });
  });
}

