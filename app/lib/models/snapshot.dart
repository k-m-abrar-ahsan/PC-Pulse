// Data contract v1 (docs/PRD.md, "Snapshot schema"). Every sensor field may be null;
// parsing never throws on missing or mistyped fields.

/// Schema version this app understands.
const int kSchemaVersion = 1;

double? _d(Object? v) => v is num ? v.toDouble() : null;
int? _i(Object? v) => v is num ? v.round() : null;
String? _s(Object? v) => v is String ? v : null;
bool? _b(Object? v) => v is bool ? v : null;
Map<String, dynamic> _m(Object? v) =>
    v is Map ? v.cast<String, dynamic>() : const <String, dynamic>{};
List<T> _list<T>(Object? v, T Function(Map<String, dynamic>) parse) =>
    v is List ? v.whereType<Map>().map((e) => parse(e.cast<String, dynamic>())).toList() : <T>[];
List<double>? _doubles(Object? v) =>
    v is List ? v.whereType<num>().map((e) => e.toDouble()).toList() : null;

class CpuStats {
  const CpuStats({
    this.name,
    this.loadPct,
    this.perCoreLoadPct,
    this.tempC,
    this.perCoreTempC,
    this.clockMhz,
    this.powerW,
  });

  final String? name;
  final double? loadPct;
  final List<double>? perCoreLoadPct;
  final double? tempC;
  final List<double>? perCoreTempC;
  final int? clockMhz;
  final double? powerW;

  factory CpuStats.fromJson(Map<String, dynamic> j) => CpuStats(
        name: _s(j['name']),
        loadPct: _d(j['load_pct']),
        perCoreLoadPct: _doubles(j['per_core_load_pct']),
        tempC: _d(j['temp_c']),
        perCoreTempC: _doubles(j['per_core_temp_c']),
        clockMhz: _i(j['clock_mhz']),
        powerW: _d(j['power_w']),
      );
}

class GpuStats {
  const GpuStats({
    this.name,
    this.loadPct,
    this.tempC,
    this.hotspotC,
    this.vramUsedMb,
    this.vramTotalMb,
    this.clockMhz,
    this.powerW,
    this.fanRpm,
    this.fanPct,
  });

  final String? name;
  final double? loadPct;
  final double? tempC;
  final double? hotspotC;
  final int? vramUsedMb;
  final int? vramTotalMb;
  final int? clockMhz;
  final double? powerW;
  final int? fanRpm;
  final int? fanPct;

  double? get vramFraction => (vramUsedMb != null && vramTotalMb != null && vramTotalMb! > 0)
      ? vramUsedMb! / vramTotalMb!
      : null;

  factory GpuStats.fromJson(Map<String, dynamic> j) => GpuStats(
        name: _s(j['name']),
        loadPct: _d(j['load_pct']),
        tempC: _d(j['temp_c']),
        hotspotC: _d(j['hotspot_c']),
        vramUsedMb: _i(j['vram_used_mb']),
        vramTotalMb: _i(j['vram_total_mb']),
        clockMhz: _i(j['clock_mhz']),
        powerW: _d(j['power_w']),
        fanRpm: _i(j['fan_rpm']),
        fanPct: _i(j['fan_pct']),
      );
}

class MemoryStats {
  const MemoryStats({this.usedBytes, this.totalBytes, this.swapUsedBytes, this.swapTotalBytes});

  final int? usedBytes;
  final int? totalBytes;
  final int? swapUsedBytes;
  final int? swapTotalBytes;

  double? get fraction =>
      (usedBytes != null && totalBytes != null && totalBytes! > 0) ? usedBytes! / totalBytes! : null;

  factory MemoryStats.fromJson(Map<String, dynamic> j) => MemoryStats(
        usedBytes: _i(j['used_bytes']),
        totalBytes: _i(j['total_bytes']),
        swapUsedBytes: _i(j['swap_used_bytes']),
        swapTotalBytes: _i(j['swap_total_bytes']),
      );
}

class Drive {
  const Drive({required this.mount, this.label, this.fs, this.totalBytes, this.usedBytes, this.diskId});

  final String mount;
  final String? label;
  final String? fs;
  final int? totalBytes;
  final int? usedBytes;
  final String? diskId;

  int? get freeBytes => (totalBytes != null && usedBytes != null) ? totalBytes! - usedBytes! : null;
  double? get fraction => (totalBytes != null && usedBytes != null && totalBytes! > 0)
      ? usedBytes! / totalBytes!
      : null;

  factory Drive.fromJson(Map<String, dynamic> j) => Drive(
        mount: _s(j['mount']) ?? '?',
        label: _s(j['label']),
        fs: _s(j['fs']),
        totalBytes: _i(j['total_bytes']),
        usedBytes: _i(j['used_bytes']),
        diskId: _s(j['disk_id']),
      );
}

class Disk {
  const Disk({
    required this.id,
    this.model,
    this.tempC,
    this.lifePct,
    this.writtenGb,
    this.readBps,
    this.writeBps,
  });

  final String id;
  final String? model;
  final double? tempC;
  final int? lifePct;
  final int? writtenGb;
  final double? readBps;
  final double? writeBps;

  factory Disk.fromJson(Map<String, dynamic> j) => Disk(
        id: _s(j['id']) ?? '?',
        model: _s(j['model']),
        tempC: _d(j['temp_c']),
        lifePct: _i(j['life_pct']),
        writtenGb: _i(j['written_gb']),
        readBps: _d(j['read_bps']),
        writeBps: _d(j['write_bps']),
      );
}

class Adapter {
  const Adapter({required this.name, this.upBps, this.downBps});

  final String name;
  final double? upBps;
  final double? downBps;

  factory Adapter.fromJson(Map<String, dynamic> j) =>
      Adapter(name: _s(j['name']) ?? '?', upBps: _d(j['up_bps']), downBps: _d(j['down_bps']));
}

class NetworkStats {
  const NetworkStats({this.upBps, this.downBps, this.adapters = const []});

  final double? upBps;
  final double? downBps;
  final List<Adapter> adapters;

  factory NetworkStats.fromJson(Map<String, dynamic> j) => NetworkStats(
        upBps: _d(j['up_bps']),
        downBps: _d(j['down_bps']),
        adapters: _list(j['adapters'], Adapter.fromJson),
      );
}

class Fan {
  const Fan({this.name, this.rpm});

  final String? name;
  final int? rpm;

  factory Fan.fromJson(Map<String, dynamic> j) => Fan(name: _s(j['name']), rpm: _i(j['rpm']));
}

class SystemStats {
  const SystemStats({this.hostname, this.os, this.uptimeS, this.batteryPct, this.onAc});

  final String? hostname;
  final String? os;
  final int? uptimeS;
  final double? batteryPct;
  final bool? onAc;

  factory SystemStats.fromJson(Map<String, dynamic> j) => SystemStats(
        hostname: _s(j['hostname']),
        os: _s(j['os']),
        uptimeS: _i(j['uptime_s']),
        batteryPct: _d(j['battery_pct']),
        onAc: _b(j['on_ac']),
      );
}

class Snapshot {
  const Snapshot({
    required this.v,
    required this.ts,
    this.cpu = const CpuStats(),
    this.gpus = const [],
    this.memory = const MemoryStats(),
    this.drives = const [],
    this.disks = const [],
    this.network = const NetworkStats(),
    this.fans = const [],
    this.system = const SystemStats(),
    this.capabilities = const {},
    this.warnings = const [],
  });

  final int v;
  final int ts;
  final CpuStats cpu;
  final List<GpuStats> gpus;
  final MemoryStats memory;
  final List<Drive> drives;
  final List<Disk> disks;
  final NetworkStats network;
  final List<Fan> fans;
  final SystemStats system;
  final Set<String> capabilities;
  final List<String> warnings;

  bool has(String capability) => capabilities.contains(capability);

  Disk? diskFor(Drive d) {
    for (final disk in disks) {
      if (disk.id == d.diskId) return disk;
    }
    return null;
  }

  /// Total disk read/write over all physical disks (the schema only has per-disk rates).
  double? get totalReadBps => _sum(disks.map((d) => d.readBps));
  double? get totalWriteBps => _sum(disks.map((d) => d.writeBps));

  static double? _sum(Iterable<double?> values) {
    final present = values.whereType<double>();
    return present.isEmpty ? null : present.fold<double>(0, (a, b) => a + b);
  }

  factory Snapshot.fromJson(Map<String, dynamic> j) => Snapshot(
        v: _i(j['v']) ?? 0,
        ts: _i(j['ts']) ?? 0,
        cpu: CpuStats.fromJson(_m(j['cpu'])),
        gpus: _list(j['gpus'], GpuStats.fromJson),
        memory: MemoryStats.fromJson(_m(j['memory'])),
        drives: _list(j['drives'], Drive.fromJson),
        disks: _list(j['disks'], Disk.fromJson),
        network: NetworkStats.fromJson(_m(j['network'])),
        fans: _list(j['fans'], Fan.fromJson),
        system: SystemStats.fromJson(_m(j['system'])),
        capabilities: (j['capabilities'] is List)
            ? (j['capabilities'] as List).whereType<String>().toSet()
            : const <String>{},
        warnings: (j['warnings'] is List)
            ? (j['warnings'] as List).whereType<String>().toList()
            : const <String>[],
      );
}

/// The `info` message: static facts about the PC and agent.
class AgentInfo {
  const AgentInfo({
    required this.v,
    this.agentVersion,
    this.name,
    this.hostname,
    this.os,
    this.cpuName,
    this.gpuNames = const [],
    this.intervalMs,
    this.demo = false,
    this.pin = true,
    this.warnings = const [],
  });

  final int v;
  final String? agentVersion;
  final String? name;
  final String? hostname;
  final String? os;
  final String? cpuName;
  final List<String> gpuNames;
  final int? intervalMs;
  final bool demo;
  final bool pin;
  final List<String> warnings;

  factory AgentInfo.fromJson(Map<String, dynamic> j) => AgentInfo(
        v: _i(j['v']) ?? 0,
        agentVersion: _s(j['agent_version']),
        name: _s(j['name']),
        hostname: _s(j['hostname']),
        os: _s(j['os']),
        cpuName: _s(j['cpu_name']),
        gpuNames: (j['gpu_names'] is List)
            ? (j['gpu_names'] as List).whereType<String>().toList()
            : const [],
        intervalMs: _i(j['interval_ms']),
        demo: _b(j['demo']) ?? false,
        pin: _b(j['pin']) ?? true,
        warnings: (j['warnings'] is List)
            ? (j['warnings'] as List).whereType<String>().toList()
            : const [],
      );
}
