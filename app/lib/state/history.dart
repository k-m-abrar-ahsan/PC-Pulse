import 'dart:collection';

/// A fixed-capacity time series: the newest [capacity] samples, oldest first.
class HistoryBuffer {
  HistoryBuffer(this.capacity) : assert(capacity > 0);

  final int capacity;
  final ListQueue<double?> _values = ListQueue<double?>();

  int get length => _values.length;
  bool get isEmpty => _values.isEmpty;

  void add(double? value) {
    _values.addLast(value);
    while (_values.length > capacity) {
      _values.removeFirst();
    }
  }

  void clear() => _values.clear();

  /// The last [count] samples (all when null), oldest first. Nulls mark gaps.
  List<double?> last([int? count]) {
    final all = _values.toList(growable: false);
    if (count == null || count >= all.length) return all;
    return all.sublist(all.length - count);
  }

  double? get latest => _values.isEmpty ? null : _values.last;

  /// Largest non-null value in the last [count] samples.
  double? maxOf([int? count]) {
    double? m;
    for (final v in last(count)) {
      if (v != null && (m == null || v > m)) m = v;
    }
    return m;
  }
}

/// Keys of the series the dashboard keeps.
abstract final class Series {
  static const cpuTemp = 'cpu_temp';
  static const cpuLoad = 'cpu_load';
  static String gpuTemp(int i) => 'gpu$i.temp';
  static String gpuLoad(int i) => 'gpu$i.load';
  static const netUp = 'net_up';
  static const netDown = 'net_down';
  static const diskRead = 'disk_read';
  static const diskWrite = 'disk_write';
}

/// All history buffers for one connection. Samples are appended once per snapshot, so at
/// the default 1 s interval 300 samples cover 5 minutes.
class History {
  History({this.capacity = 300});

  final int capacity;
  final Map<String, HistoryBuffer> _series = {};

  HistoryBuffer operator [](String key) => _series.putIfAbsent(key, () => HistoryBuffer(capacity));

  void add(String key, double? value) => this[key].add(value);

  void clear() => _series.clear();
}
