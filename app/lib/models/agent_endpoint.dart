/// A PC the app knows about: found by discovery, entered by hand, or remembered.
class PairedPc {
  const PairedPc({required this.name, required this.host, required this.port, this.pin = ''});

  final String name;
  final String host;
  final int port;
  final String pin;

  String get id => '$host:$port';

  PairedPc copyWith({String? name, String? host, int? port, String? pin}) => PairedPc(
        name: name ?? this.name,
        host: host ?? this.host,
        port: port ?? this.port,
        pin: pin ?? this.pin,
      );

  Map<String, dynamic> toJson() => {'name': name, 'host': host, 'port': port, 'pin': pin};

  factory PairedPc.fromJson(Map<String, dynamic> j) => PairedPc(
        name: j['name'] as String? ?? '${j['host']}',
        host: j['host'] as String,
        port: (j['port'] as num?)?.toInt() ?? 8765,
        pin: j['pin'] as String? ?? '',
      );
}

/// A reply to the UDP `PCPULSE_DISCOVER` probe.
class DiscoveredAgent {
  const DiscoveredAgent({
    required this.name,
    required this.host,
    required this.port,
    required this.v,
    required this.pinRequired,
  });

  final String name;
  final String host;
  final int port;
  final int v;
  final bool pinRequired;

  String get id => '$host:$port';

  /// Parses a discovery reply; null if it isn't one.
  static DiscoveredAgent? tryParse(Map<String, dynamic> j, {String? fallbackHost}) {
    if (j['app'] != 'pcpulse') return null;
    final host = (j['host'] is String && (j['host'] as String).isNotEmpty)
        ? j['host'] as String
        : fallbackHost;
    final port = j['port'];
    if (host == null || port is! num) return null;
    return DiscoveredAgent(
      name: j['name'] is String ? j['name'] as String : host,
      host: host,
      port: port.toInt(),
      v: (j['v'] as num?)?.toInt() ?? 0,
      pinRequired: j['pin'] is bool ? j['pin'] as bool : true,
    );
  }
}
