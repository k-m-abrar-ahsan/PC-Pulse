import '../util/format.dart';
import 'thresholds.dart';

enum ThemeId { neon, minimal, retro }

enum OrientationLock { auto, portrait, landscape }

/// Dashboard cards, in default order. `gpu` expands to one card per GPU.
enum CardId { cpu, gpu, tempHistory, loadHistory, memory, storage, network, diskActivity, fans, media }

/// A card's size in grid cells: half a cell's height (two stack in one cell), one cell, two
/// cells side by side (the full width on a phone), or two cells stacked.
enum CardSize { short, small, wide, tall }

/// Cards that start out wide: charts and lists, which need the room.
const Set<CardId> kWideByDefault = {
  CardId.tempHistory,
  CardId.loadHistory,
  CardId.storage,
  CardId.network,
  CardId.diskActivity,
};

CardSize defaultCardSize(CardId c) => kWideByDefault.contains(c) ? CardSize.wide : CardSize.small;

Map<String, String> _sizesToJson(Map<CardId, CardSize> m) => {for (final e in m.entries) e.key.name: e.value.name};

Map<CardId, CardSize> _sizesFromJson(Object? v) => {
      if (v is Map)
        for (final e in v.entries)
          if (CardId.values.any((c) => c.name == e.key) && CardSize.values.any((z) => z.name == e.value))
            CardId.values.byName(e.key as String): CardSize.values.byName(e.value as String),
    };

/// The big number in the middle of a card's gauge: its temperature or its load.
enum CardFocus { temp, load }

/// Cards whose main number can be chosen (CPU and GPU: load gauge plus temperature).
const Set<CardId> kFocusCards = {CardId.cpu, CardId.gpu};

Map<String, String> _focusToJson(Map<CardId, CardFocus> m) => {for (final e in m.entries) e.key.name: e.value.name};

Map<CardId, CardFocus> _focusFromJson(Object? v) => {
      if (v is Map)
        for (final e in v.entries)
          if (kFocusCards.any((c) => c.name == e.key) && CardFocus.values.any((f) => f.name == e.value))
            CardId.values.byName(e.key as String): CardFocus.values.byName(e.value as String),
    };

enum MediaMode { off, card, background, ambient }

enum MediaFit { fit, fill, stretch }

/// Display mode layouts: the chosen cards in a grid, or the fixed "Glance" design (load
/// rings, temperatures, chart, clock, GIF).
enum DisplayLayout { cards, glance }

/// Stable keys for a PC's GPUs, used to remember which ones to hide: the GPU's name, with
/// " #2", " #3"... for further GPUs of the same model (in the agent's order).
List<String> gpuKeys(Iterable<String?> names) {
  final seen = <String, int>{};
  return [
    for (final name in names)
      () {
        final base = (name == null || name.trim().isEmpty) ? 'GPU' : name.trim();
        final n = seen[base] = (seen[base] ?? 0) + 1;
        return n == 1 ? base : '$base #$n';
      }(),
  ];
}

/// Indices of the GPUs not in [hidden], in order.
List<int> shownGpuIndices(Iterable<String?> names, Set<String> hidden) {
  final keys = gpuKeys(names);
  return [for (var i = 0; i < keys.length; i++) if (!hidden.contains(keys[i])) i];
}

Set<String> _strings(Object? v) => v is List ? v.whereType<String>().toSet() : <String>{};

T _enum<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

class MediaItem {
  const MediaItem({required this.id, required this.source, this.isUrl = false, this.fit = MediaFit.fit});

  final String id;

  /// A file path inside app storage, or an http(s) URL.
  final String source;
  final bool isUrl;
  final MediaFit fit;

  MediaItem copyWith({MediaFit? fit}) =>
      MediaItem(id: id, source: source, isUrl: isUrl, fit: fit ?? this.fit);

  Map<String, dynamic> toJson() => {'id': id, 'source': source, 'url': isUrl, 'fit': fit.name};

  static MediaItem? fromJson(Object? j) {
    if (j is! Map || j['source'] is! String) return null;
    return MediaItem(
      id: j['id'] as String? ?? j['source'] as String,
      source: j['source'] as String,
      isUrl: j['url'] == true,
      fit: _enum(MediaFit.values, j['fit'], MediaFit.fit),
    );
  }
}

class MediaSettings {
  const MediaSettings({
    this.mode = MediaMode.off,
    this.items = const [],
    this.rotateMinutes = 5,
    this.shuffle = false,
    this.bgOpacity = 0.35,
    this.bgBlur = 6,
    this.ambientAfterMinutes = 0,
    this.ambientDim = 0.0,
  });

  final MediaMode mode;
  final List<MediaItem> items;
  final int rotateMinutes;
  final bool shuffle;
  final double bgOpacity;
  final double bgBlur;

  /// Minutes without a touch before ambient mode starts; 0 = never automatically.
  final int ambientAfterMinutes;

  /// 0 (no dimming) .. 0.8 (very dark) while in ambient mode.
  final double ambientDim;

  MediaSettings copyWith({
    MediaMode? mode,
    List<MediaItem>? items,
    int? rotateMinutes,
    bool? shuffle,
    double? bgOpacity,
    double? bgBlur,
    int? ambientAfterMinutes,
    double? ambientDim,
  }) =>
      MediaSettings(
        mode: mode ?? this.mode,
        items: items ?? this.items,
        rotateMinutes: rotateMinutes ?? this.rotateMinutes,
        shuffle: shuffle ?? this.shuffle,
        bgOpacity: bgOpacity ?? this.bgOpacity,
        bgBlur: bgBlur ?? this.bgBlur,
        ambientAfterMinutes: ambientAfterMinutes ?? this.ambientAfterMinutes,
        ambientDim: ambientDim ?? this.ambientDim,
      );

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'items': items.map((e) => e.toJson()).toList(),
        'rotate_minutes': rotateMinutes,
        'shuffle': shuffle,
        'bg_opacity': bgOpacity,
        'bg_blur': bgBlur,
        'ambient_after_minutes': ambientAfterMinutes,
        'ambient_dim': ambientDim,
      };

  factory MediaSettings.fromJson(Map<String, dynamic> j) {
    const d = MediaSettings();
    double num0(Object? v, double f) => v is num ? v.toDouble() : f;
    int int0(Object? v, int f) => v is num ? v.toInt() : f;
    return MediaSettings(
      mode: _enum(MediaMode.values, j['mode'], d.mode),
      items: (j['items'] is List)
          ? (j['items'] as List).map(MediaItem.fromJson).whereType<MediaItem>().toList()
          : const [],
      rotateMinutes: int0(j['rotate_minutes'], d.rotateMinutes).clamp(1, 240),
      shuffle: j['shuffle'] == true,
      bgOpacity: num0(j['bg_opacity'], d.bgOpacity).clamp(0.05, 1.0),
      bgBlur: num0(j['bg_blur'], d.bgBlur).clamp(0.0, 30.0),
      ambientAfterMinutes: int0(j['ambient_after_minutes'], d.ambientAfterMinutes).clamp(0, 120),
      ambientDim: num0(j['ambient_dim'], d.ambientDim).clamp(0.0, 0.8),
    );
  }
}

/// Display mode: the phone as a dedicated, full-screen dashboard.
class DisplaySettings {
  const DisplaySettings({
    this.layout = DisplayLayout.cards,
    this.cards = const [CardId.cpu, CardId.gpu, CardId.memory, CardId.network],
    this.hiddenGpus = const {},
    this.focus = const {},
    this.sizes = const {},
    this.columns = 0,
    this.orientation = OrientationLock.auto,
    this.pixelShift = true,
    this.dim = 0.0,
    this.startOnLaunch = false,
  });

  final DisplayLayout layout;

  /// The cards to show, in order (Cards layout). `gpu` expands to one card per GPU.
  final List<CardId> cards;

  /// GPUs (keys from [gpuKeys]) left out of display mode: no card, and Glance shows the
  /// first GPU that isn't hidden.
  final Set<String> hiddenGpus;

  /// Main number per card (CPU, GPU) in display mode; missing means temperature.
  final Map<CardId, CardFocus> focus;

  /// 0 = pick the column count that makes the cards largest.
  final int columns;
  final OrientationLock orientation;

  /// Moves everything a few pixels every couple of minutes (OLED burn-in).
  final bool pixelShift;

  /// 0 (none) .. 0.7 dark overlay, for a display left on at night.
  final double dim;

  /// Open straight into display mode when the app starts.
  final bool startOnLaunch;

  /// Card sizes in display mode; missing means small (one cell).
  final Map<CardId, CardSize> sizes;

  CardSize sizeOf(CardId c) => sizes[c] ?? CardSize.small;

  DisplaySettings copyWith({
    DisplayLayout? layout,
    List<CardId>? cards,
    Set<String>? hiddenGpus,
    Map<CardId, CardFocus>? focus,
    Map<CardId, CardSize>? sizes,
    int? columns,
    OrientationLock? orientation,
    bool? pixelShift,
    double? dim,
    bool? startOnLaunch,
  }) =>
      DisplaySettings(
        layout: layout ?? this.layout,
        cards: cards ?? this.cards,
        hiddenGpus: hiddenGpus ?? this.hiddenGpus,
        focus: focus ?? this.focus,
        sizes: sizes ?? this.sizes,
        columns: columns ?? this.columns,
        orientation: orientation ?? this.orientation,
        pixelShift: pixelShift ?? this.pixelShift,
        dim: dim ?? this.dim,
        startOnLaunch: startOnLaunch ?? this.startOnLaunch,
      );

  Map<String, dynamic> toJson() => {
        'layout': layout.name,
        'cards': cards.map((c) => c.name).toList(),
        'hidden_gpus': hiddenGpus.toList(),
        'focus': _focusToJson(focus),
        'sizes': _sizesToJson(sizes),
        'columns': columns,
        'orientation': orientation.name,
        'pixel_shift': pixelShift,
        'dim': dim,
        'start_on_launch': startOnLaunch,
      };

  factory DisplaySettings.fromJson(Map<String, dynamic> j) {
    const d = DisplaySettings();
    return DisplaySettings(
      layout: _enum(DisplayLayout.values, j['layout'], d.layout),
      cards: j['cards'] is List
          ? <CardId>{
              for (final n in j['cards'] as List)
                if (CardId.values.any((c) => c.name == n)) CardId.values.byName(n as String),
            }.toList()
          : d.cards,
      hiddenGpus: _strings(j['hidden_gpus']),
      focus: _focusFromJson(j['focus']),
      sizes: _sizesFromJson(j['sizes']),
      columns: j['columns'] is num ? (j['columns'] as num).toInt().clamp(0, 4) : d.columns,
      orientation: _enum(OrientationLock.values, j['orientation'], d.orientation),
      pixelShift: j['pixel_shift'] is bool ? j['pixel_shift'] as bool : d.pixelShift,
      dim: j['dim'] is num ? (j['dim'] as num).toDouble().clamp(0.0, 0.7) : d.dim,
      startOnLaunch: j['start_on_launch'] == true,
    );
  }
}

/// Refresh intervals offered in Settings (the agent accepts 250-5000 ms).
const List<int> kIntervalChoices = [250, 500, 1000, 2000, 5000];

class AppSettings {
  const AppSettings({
    this.theme = ThemeId.neon,
    this.accents = const {},
    this.tempUnit = TempUnit.celsius,
    this.rateUnit = RateUnit.bytes,
    this.intervalMs = 1000,
    this.thresholds = const Thresholds(),
    this.cardOrder = CardId.values,
    this.hiddenCards = const {},
    this.hiddenGpus = const {},
    this.focus = const {},
    this.cardSizes = const {},
    this.keepScreenOn = true,
    this.immersive = false,
    this.orientation = OrientationLock.auto,
    this.alertVibrate = true,
    this.alertNotify = false,
    this.tempHistoryLong = false,
    this.loadHistoryLong = false,
    this.media = const MediaSettings(),
    this.display = const DisplaySettings(),
  });

  final ThemeId theme;

  /// Accent colour overrides per theme (ARGB).
  final Map<ThemeId, int> accents;
  final TempUnit tempUnit;
  final RateUnit rateUnit;
  final int intervalMs;
  final Thresholds thresholds;
  final List<CardId> cardOrder;
  final Set<CardId> hiddenCards;

  /// GPUs (keys from [gpuKeys]) without a dashboard card.
  final Set<String> hiddenGpus;

  /// Main number per card (CPU, GPU) on the dashboard; missing means temperature.
  final Map<CardId, CardFocus> focus;

  /// Dashboard card sizes chosen by the user; missing means [defaultCardSize].
  final Map<CardId, CardSize> cardSizes;
  final bool keepScreenOn;
  final bool immersive;
  final OrientationLock orientation;
  final bool alertVibrate;
  final bool alertNotify;

  /// Temperature history shows 5 minutes instead of 60 s.
  final bool tempHistoryLong;

  /// Load history shows 5 minutes instead of 60 s.
  final bool loadHistoryLong;
  final MediaSettings media;
  final DisplaySettings display;

  CardSize sizeOf(CardId c) => cardSizes[c] ?? defaultCardSize(c);

  bool get alertsEnabled => alertVibrate || alertNotify;

  /// Visible cards in order. The media card shows only in "card" media mode.
  List<CardId> get visibleCards => cardOrder
      .where((c) => !hiddenCards.contains(c))
      .where((c) => c != CardId.media || media.mode == MediaMode.card)
      .toList();

  AppSettings copyWith({
    ThemeId? theme,
    Map<ThemeId, int>? accents,
    TempUnit? tempUnit,
    RateUnit? rateUnit,
    int? intervalMs,
    Thresholds? thresholds,
    List<CardId>? cardOrder,
    Set<CardId>? hiddenCards,
    Set<String>? hiddenGpus,
    Map<CardId, CardFocus>? focus,
    Map<CardId, CardSize>? cardSizes,
    bool? keepScreenOn,
    bool? immersive,
    OrientationLock? orientation,
    bool? alertVibrate,
    bool? alertNotify,
    bool? tempHistoryLong,
    bool? loadHistoryLong,
    MediaSettings? media,
    DisplaySettings? display,
  }) =>
      AppSettings(
        theme: theme ?? this.theme,
        accents: accents ?? this.accents,
        tempUnit: tempUnit ?? this.tempUnit,
        rateUnit: rateUnit ?? this.rateUnit,
        intervalMs: intervalMs ?? this.intervalMs,
        thresholds: thresholds ?? this.thresholds,
        cardOrder: cardOrder ?? this.cardOrder,
        hiddenCards: hiddenCards ?? this.hiddenCards,
        hiddenGpus: hiddenGpus ?? this.hiddenGpus,
        focus: focus ?? this.focus,
        cardSizes: cardSizes ?? this.cardSizes,
        keepScreenOn: keepScreenOn ?? this.keepScreenOn,
        immersive: immersive ?? this.immersive,
        orientation: orientation ?? this.orientation,
        alertVibrate: alertVibrate ?? this.alertVibrate,
        alertNotify: alertNotify ?? this.alertNotify,
        tempHistoryLong: tempHistoryLong ?? this.tempHistoryLong,
        loadHistoryLong: loadHistoryLong ?? this.loadHistoryLong,
        media: media ?? this.media,
        display: display ?? this.display,
      );

  Map<String, dynamic> toJson() => {
        'theme': theme.name,
        'accents': {for (final e in accents.entries) e.key.name: e.value},
        'temp_unit': tempUnit.name,
        'rate_unit': rateUnit.name,
        'interval_ms': intervalMs,
        'thresholds': thresholds.toJson(),
        'card_order': cardOrder.map((c) => c.name).toList(),
        'hidden_cards': hiddenCards.map((c) => c.name).toList(),
        'hidden_gpus': hiddenGpus.toList(),
        'focus': _focusToJson(focus),
        'card_sizes': _sizesToJson(cardSizes),
        'keep_screen_on': keepScreenOn,
        'immersive': immersive,
        'orientation': orientation.name,
        'alert_vibrate': alertVibrate,
        'alert_notify': alertNotify,
        'temp_history_long': tempHistoryLong,
        'load_history_long': loadHistoryLong,
        'media': media.toJson(),
        'display': display.toJson(),
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) {
    const d = AppSettings();
    bool b(String k, bool f) => j[k] is bool ? j[k] as bool : f;
    final order = <CardId>[
      if (j['card_order'] is List)
        for (final n in j['card_order'] as List)
          if (CardId.values.any((c) => c.name == n)) CardId.values.byName(n as String),
    ];
    // A card added in a later version goes after the card it follows by default.
    for (final c in CardId.values) {
      if (order.contains(c)) continue;
      final i = c.index == 0 ? -1 : order.indexOf(CardId.values[c.index - 1]);
      order.insert(i + 1, c);
    }
    final accents = <ThemeId, int>{};
    if (j['accents'] is Map) {
      (j['accents'] as Map).forEach((k, v) {
        if (v is int && ThemeId.values.any((t) => t.name == k)) {
          accents[ThemeId.values.byName(k as String)] = v;
        }
      });
    }
    final interval = j['interval_ms'] is num ? (j['interval_ms'] as num).toInt() : d.intervalMs;
    return AppSettings(
      theme: _enum(ThemeId.values, j['theme'], d.theme),
      accents: accents,
      tempUnit: _enum(TempUnit.values, j['temp_unit'], d.tempUnit),
      rateUnit: _enum(RateUnit.values, j['rate_unit'], d.rateUnit),
      intervalMs: interval.clamp(250, 5000),
      thresholds: j['thresholds'] is Map
          ? Thresholds.fromJson((j['thresholds'] as Map).cast<String, dynamic>())
          : d.thresholds,
      cardOrder: order.toSet().toList(),
      hiddenCards: {
        if (j['hidden_cards'] is List)
          for (final n in j['hidden_cards'] as List)
            if (CardId.values.any((c) => c.name == n)) CardId.values.byName(n as String),
      },
      hiddenGpus: _strings(j['hidden_gpus']),
      focus: _focusFromJson(j['focus']),
      cardSizes: _sizesFromJson(j['card_sizes']),
      keepScreenOn: b('keep_screen_on', d.keepScreenOn),
      immersive: b('immersive', d.immersive),
      orientation: _enum(OrientationLock.values, j['orientation'], d.orientation),
      alertVibrate: b('alert_vibrate', d.alertVibrate),
      alertNotify: b('alert_notify', d.alertNotify),
      tempHistoryLong: b('temp_history_long', d.tempHistoryLong),
      loadHistoryLong: b('load_history_long', d.loadHistoryLong),
      media: j['media'] is Map
          ? MediaSettings.fromJson((j['media'] as Map).cast<String, dynamic>())
          : d.media,
      display: j['display'] is Map
          ? DisplaySettings.fromJson((j['display'] as Map).cast<String, dynamic>())
          : d.display,
    );
  }
}
