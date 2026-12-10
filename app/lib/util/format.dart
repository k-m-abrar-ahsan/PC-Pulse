/// Shown for any value the agent reports as null.
const String kDash = '—';

enum TempUnit { celsius, fahrenheit }

enum RateUnit { bytes, bits }

double cToF(double c) => c * 9 / 5 + 32;

double convertTemp(double c, TempUnit unit) => unit == TempUnit.celsius ? c : cToF(c);

String tempSymbol(TempUnit unit) => unit == TempUnit.celsius ? '°C' : '°F';

/// `61.2 °C`, `142 °F`, or a dash.
String formatTemp(double? c, TempUnit unit, {bool withUnit = true}) {
  if (c == null) return kDash;
  final v = convertTemp(c, unit).round();
  return withUnit ? '$v${tempSymbol(unit)}' : '$v°';
}

String formatPct(double? v, {int digits = 0}) => v == null ? kDash : '${v.toStringAsFixed(digits)}%';

const _byteUnits = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];

/// Binary units (1 KB = 1024 B), which is what Windows Explorer shows.
String formatBytes(num? bytes, {int digits = 1}) {
  if (bytes == null) return kDash;
  var v = bytes.toDouble();
  var i = 0;
  while (v.abs() >= 1024 && i < _byteUnits.length - 1) {
    v /= 1024;
    i++;
  }
  final d = i == 0 ? 0 : (v >= 100 ? 0 : digits);
  return '${v.toStringAsFixed(d)} ${_byteUnits[i]}';
}

/// A throughput with automatically scaled units: `2.3 MB/s`, or `18.9 Mb/s` in bits.
String formatRate(num? bytesPerSecond, RateUnit unit) {
  if (bytesPerSecond == null) return kDash;
  if (unit == RateUnit.bytes) return '${formatBytes(bytesPerSecond)}/s';
  var v = bytesPerSecond * 8.0;
  const units = ['b/s', 'Kb/s', 'Mb/s', 'Gb/s', 'Tb/s'];
  var i = 0;
  while (v.abs() >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  final d = i == 0 ? 0 : (v >= 100 ? 0 : 1);
  return '${v.toStringAsFixed(d)} ${units[i]}';
}

/// `3d 4h`, `4h 12m`, `12m`.
String formatUptime(int? seconds) {
  if (seconds == null) return kDash;
  final d = seconds ~/ 86400;
  final h = (seconds % 86400) ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  if (d > 0) return '${d}d ${h}h';
  if (h > 0) return '${h}h ${m}m';
  return '${m}m';
}

String formatMhz(int? mhz) {
  if (mhz == null) return kDash;
  return mhz >= 1000 ? '${(mhz / 1000).toStringAsFixed(2)} GHz' : '$mhz MHz';
}

String formatWatts(double? w) => w == null ? kDash : '${w.round()} W';

String formatRpm(int? rpm) => rpm == null ? kDash : '$rpm RPM';
