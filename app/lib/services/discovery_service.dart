import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/agent_endpoint.dart';
import 'platform_net.dart';

const int kDiscoveryPort = 8766;
const String kDiscoveryProbe = 'PCPULSE_DISCOVER';

/// Finds agents on the LAN: broadcasts `PCPULSE_DISCOVER` to 255.255.255.255 and each
/// subnet broadcast address every [interval] for [duration], and emits each new reply.
class DiscoveryService {
  DiscoveryService({
    this.interval = const Duration(seconds: 2),
    this.duration = const Duration(seconds: 6),
    this.port = kDiscoveryPort,
  });

  final Duration interval;
  final Duration duration;
  final int port;

  /// Emits each agent once, as soon as it answers. Completes after [duration].
  Stream<DiscoveredAgent> scan() {
    late final StreamController<DiscoveredAgent> out;
    RawDatagramSocket? socket;
    Timer? ticker;
    Timer? stopper;
    final seen = <String>{};

    Future<void> stop() async {
      ticker?.cancel();
      stopper?.cancel();
      socket?.close();
      socket = null;
      await PlatformNet.releaseMulticastLock();
      if (!out.isClosed) await out.close();
    }

    Future<void> start() async {
      await PlatformNet.acquireMulticastLock();
      try {
        socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      } on SocketException catch (e) {
        out.addError(e);
        await stop();
        return;
      }
      final s = socket!..broadcastEnabled = true;
      s.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = s.receive();
        if (dg == null) return;
        final agent = parseReply(dg.data, dg.address.address);
        if (agent != null && seen.add(agent.id) && !out.isClosed) out.add(agent);
      });

      final targets = <InternetAddress>{
        InternetAddress('255.255.255.255'),
        ...await PlatformNet.broadcastAddresses(),
        // A local agent (Windows build on the same PC) answers on loopback too.
        if (!Platform.isAndroid) InternetAddress.loopbackIPv4,
      };
      final probe = utf8.encode(kDiscoveryProbe);
      void send() {
        for (final t in targets) {
          try {
            socket?.send(probe, t, port);
          } on SocketException catch (_) {}
        }
      }

      send();
      ticker = Timer.periodic(interval, (_) => send());
      stopper = Timer(duration, stop);
    }

    out = StreamController<DiscoveredAgent>(onListen: start, onCancel: stop);
    return out.stream;
  }

  static DiscoveredAgent? parseReply(List<int> data, String fromHost) {
    try {
      final j = jsonDecode(utf8.decode(data));
      if (j is! Map) return null;
      return DiscoveredAgent.tryParse(j.cast<String, dynamic>(), fallbackHost: fromHost);
    } on FormatException catch (_) {
      return null;
    }
  }
}
