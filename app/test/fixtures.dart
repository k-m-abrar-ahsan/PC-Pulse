import 'package:pcpulse/models/snapshot.dart';

/// The example snapshot from docs/PRD.md, plus a second drive and two fans.
Map<String, dynamic> fullSnapshotJson({double cpuTemp = 61.2, double cpuLoad = 37.5, double driveUsed = 612345678848}) => {
      'type': 'stats',
      'v': 1,
      'ts': 1765347000123,
      'cpu': {
        'name': 'AMD Ryzen 7 5800X',
        'load_pct': cpuLoad,
        'per_core_load_pct': [41.0, 22.5, 60.1, 18.0],
        'temp_c': cpuTemp,
        'per_core_temp_c': [58.0, 60.5, 62.0, 59.1],
        'clock_mhz': 4450,
        'power_w': 72.4,
      },
      'gpus': [
        {
          'name': 'NVIDIA GeForce RTX 3070',
          'load_pct': 88.0,
          'temp_c': 67.0,
          'hotspot_c': 79.5,
          'vram_used_mb': 6120,
          'vram_total_mb': 8192,
          'clock_mhz': 1905,
          'power_w': 198.3,
          'fan_rpm': 1650,
          'fan_pct': 55,
        },
      ],
      'memory': {
        'used_bytes': 13421772800,
        'total_bytes': 34359738368,
        'swap_used_bytes': 0,
        'swap_total_bytes': 4294967296,
      },
      'drives': [
        {
          'mount': 'C:\\',
          'label': 'System',
          'fs': 'NTFS',
          'total_bytes': 1000202039296,
          'used_bytes': driveUsed,
          'disk_id': 'disk0',
        },
        {
          'mount': 'D:\\',
          'label': 'Games',
          'fs': 'NTFS',
          'total_bytes': 2000398934016,
          'used_bytes': 1840000000000,
          'disk_id': 'disk1',
        },
      ],
      'disks': [
        {
          'id': 'disk0',
          'model': 'Samsung SSD 980 PRO 1TB',
          'temp_c': 44.0,
          'life_pct': 97,
          'written_gb': 18234,
          'read_bps': 1048576,
          'write_bps': 524288,
        },
        {'id': 'disk1', 'model': 'HDD', 'temp_c': null, 'life_pct': null, 'written_gb': null, 'read_bps': 0, 'write_bps': 0},
      ],
      'network': {
        'up_bps': 81920,
        'down_bps': 2457600,
        'adapters': [
          {'name': 'Ethernet', 'up_bps': 81920, 'down_bps': 2457600},
        ],
      },
      'fans': [
        {'name': 'CPU Fan', 'rpm': 1100},
        {'name': 'Case Fan 1', 'rpm': 850},
      ],
      'system': {
        'hostname': 'GAMING-PC',
        'os': 'Windows 11 Pro 24H2',
        'uptime_s': 183045,
        'battery_pct': null,
        'on_ac': null,
      },
      'capabilities': ['cpu_temp', 'gpu', 'disk_health', 'fans'],
      'warnings': <String>[],
    };

/// What a laptop without admin rights and without a GPU sends: lots of nulls.
Map<String, dynamic> sparseSnapshotJson() => {
      'type': 'stats',
      'v': 1,
      'ts': 1765347000123,
      'cpu': {
        'name': 'Intel Core i5',
        'load_pct': 12.0,
        'per_core_load_pct': null,
        'temp_c': null,
        'per_core_temp_c': null,
        'clock_mhz': null,
        'power_w': null,
      },
      'gpus': <Object>[],
      'memory': {'used_bytes': 1000, 'total_bytes': 4000, 'swap_used_bytes': null, 'swap_total_bytes': null},
      'drives': [
        {'mount': 'C:\\', 'label': null, 'fs': 'NTFS', 'total_bytes': 1000, 'used_bytes': 500, 'disk_id': null},
      ],
      'disks': <Object>[],
      'network': {'up_bps': null, 'down_bps': null, 'adapters': <Object>[]},
      'fans': <Object>[],
      'system': {'hostname': 'LAPTOP', 'os': 'Windows 10', 'uptime_s': 60, 'battery_pct': 80, 'on_ac': true},
      'capabilities': ['battery'],
      'warnings': ['Not running as administrator: CPU temperature ... unavailable.'],
    };

Snapshot fullSnapshot({double cpuTemp = 61.2, double cpuLoad = 37.5, double driveUsed = 612345678848}) =>
    Snapshot.fromJson(fullSnapshotJson(cpuTemp: cpuTemp, cpuLoad: cpuLoad, driveUsed: driveUsed));

Snapshot sparseSnapshot() => Snapshot.fromJson(sparseSnapshotJson());
