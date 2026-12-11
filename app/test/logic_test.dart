import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pcpulse/models/agent_endpoint.dart';
import 'package:pcpulse/models/snapshot.dart';
import 'package:pcpulse/services/agent_connection.dart';
import 'package:pcpulse/services/alerts.dart';
import 'package:pcpulse/services/discovery_service.dart';
import 'package:pcpulse/state/app_settings.dart';
import 'package:pcpulse/state/history.dart';
import 'package:pcpulse/state/thresholds.dart';
import 'package:pcpulse/util/format.dart';
import 'package:pcpulse/widgets/dashboard_grid.dart';
import 'package:pcpulse/widgets/display_grid.dart';
import 'package:pcpulse/widgets/glance_view.dart';
import 'package:pcpulse/widgets/media_view.dart';

import 'fixtures.dart';

void main() {
  group('Snapshot.fromJson', () {
    test('full snapshot', () {
      final s = fullSnapshot();
      expect(s.v, 1);
      expect(s.cpu.name, 'AMD Ryzen 7 5800X');
      expect(s.cpu.tempC, 61.2);
      expect(s.cpu.perCoreLoadPct, [41.0, 22.5, 60.1, 18.0]);
      expect(s.cpu.clockMhz, 4450);
      expect(s.gpus.single.vramFraction, closeTo(6120 / 8192, 1e-9));
      expect(s.gpus.single.fanRpm, 1650);
      expect(s.memory.fraction, closeTo(13421772800 / 34359738368, 1e-9));
      expect(s.drives.first.mount, 'C:\\');
      expect(s.drives.first.freeBytes, 1000202039296 - 612345678848);
      expect(s.diskFor(s.drives.first)!.lifePct, 97);
      expect(s.network.adapters.single.name, 'Ethernet');
      expect(s.fans.length, 2);
      expect(s.system.uptimeS, 183045);
      expect(s.system.batteryPct, isNull);
      expect(s.has('cpu_temp'), isTrue);
      expect(s.totalReadBps, 1048576);
      expect(s.totalWriteBps, 524288);
    });

    test('sparse snapshot with nulls and empty lists', () {
      final s = sparseSnapshot();
      expect(s.cpu.tempC, isNull);
      expect(s.cpu.perCoreLoadPct, isNull);
      expect(s.gpus, isEmpty);
      expect(s.memory.swapTotalBytes, isNull);
      expect(s.drives.single.diskId, isNull);
      expect(s.diskFor(s.drives.single), isNull);
      expect(s.network.downBps, isNull);
      expect(s.totalReadBps, isNull);
      expect(s.system.onAc, isTrue);
      expect(s.warnings.single, startsWith('Not running as administrator'));
    });

    test('missing sections and wrong types never throw', () {
      final s = Snapshot.fromJson({
        'v': 1,
        'cpu': 'oops',
        'gpus': [null, 3, {'name': 'G', 'load_pct': '50'}],
        'drives': {'a': 1},
        'capabilities': [1, 'gpu'],
      });
      expect(s.cpu.loadPct, isNull);
      expect(s.gpus.single.name, 'G');
      expect(s.gpus.single.loadPct, isNull);
      expect(s.drives, isEmpty);
      expect(s.capabilities, {'gpu'});
      expect(s.ts, 0);
    });

    test('round-trips through JSON text like the WebSocket delivers it', () {
      final s = Snapshot.fromJson(jsonDecode(jsonEncode(fullSnapshotJson())) as Map<String, dynamic>);
      expect(s.cpu.clockMhz, 4450);
    });

    test('info message', () {
      final info = AgentInfo.fromJson({
        'type': 'info',
        'v': 1,
        'agent_version': '0.1.0',
        'name': 'Desk',
        'gpu_names': ['A', 2],
        'interval_ms': 500,
        'demo': true,
        'pin': false,
      });
      expect(info.name, 'Desk');
      expect(info.gpuNames, ['A']);
      expect(info.intervalMs, 500);
      expect(info.demo, isTrue);
      expect(info.pin, isFalse);
    });
  });

  group('discovery reply', () {
    test('parses the contract example', () {
      final a = DiscoveryService.parseReply(
        utf8.encode('{"app":"pcpulse","name":"GAMING-PC","host":"192.168.1.20","port":8765,"v":1,"pin":true}'),
        '192.168.1.20',
      )!;
      expect((a.name, a.host, a.port, a.v, a.pinRequired), ('GAMING-PC', '192.168.1.20', 8765, 1, true));
      expect(a.id, '192.168.1.20:8765');
    });

    test('falls back to the sender address and rejects other apps', () {
      expect(DiscoveryService.parseReply(utf8.encode('{"app":"pcpulse","port":8765}'), '10.0.0.9')!.host, '10.0.0.9');
      expect(DiscoveryService.parseReply(utf8.encode('{"app":"other","port":1}'), 'x'), isNull);
      expect(DiscoveryService.parseReply(utf8.encode('not json'), 'x'), isNull);
    });

    test('paired PC JSON round trip', () {
      const pc = PairedPc(name: 'A', host: '1.2.3.4', port: 9000, pin: '012345');
      final back = PairedPc.fromJson(pc.toJson());
      expect((back.name, back.host, back.port, back.pin), ('A', '1.2.3.4', 9000, '012345'));
    });
  });

  group('formatting', () {
    test('bytes use binary units', () {
      expect(formatBytes(null), kDash);
      expect(formatBytes(512), '512 B');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(13421772800), '12.5 GB');
      expect(formatBytes(1000202039296), '932 GB');
      expect(formatBytes(4 * math.pow(1024, 4)), '4.0 TB');
    });

    test('rates scale automatically, in bytes or bits', () {
      expect(formatRate(0, RateUnit.bytes), '0 B/s');
      expect(formatRate(81920, RateUnit.bytes), '80.0 KB/s');
      expect(formatRate(2457600, RateUnit.bytes), '2.3 MB/s');
      expect(formatRate(2457600, RateUnit.bits), '19.7 Mb/s');
      expect(formatRate(100, RateUnit.bits), '800 b/s');
      expect(formatRate(125000000, RateUnit.bits), '1.0 Gb/s');
      expect(formatRate(null, RateUnit.bits), kDash);
    });

    test('temperatures in °C and °F', () {
      expect(formatTemp(61.2, TempUnit.celsius), '61°C');
      expect(formatTemp(100, TempUnit.fahrenheit), '212°F');
      expect(formatTemp(0, TempUnit.fahrenheit), '32°F');
      expect(formatTemp(null, TempUnit.fahrenheit), kDash);
      expect(cToF(37), closeTo(98.6, 1e-9));
    });

    test('uptime, clocks, percentages', () {
      expect(formatUptime(183045), '2d 2h');
      expect(formatUptime(3725), '1h 2m');
      expect(formatUptime(59), '0m');
      expect(formatMhz(4450), '4.45 GHz');
      expect(formatMhz(900), '900 MHz');
      expect(formatPct(37.5), '38%');
      expect(formatPct(null), kDash);
    });
  });

  group('thresholds', () {
    const t = Limits(75, 90);
    const colors = LevelColors(ok: Color(0xFF00FF00), warn: Color(0xFFFFFF00), crit: Color(0xFFFF0000));

    test('levels at the edges', () {
      expect(t.levelOf(null), Level.normal);
      expect(t.levelOf(74.9), Level.normal);
      expect(t.levelOf(75), Level.warning);
      expect(t.levelOf(89.9), Level.warning);
      expect(t.levelOf(90), Level.critical);
    });

    test('colour runs green, amber, red', () {
      expect(colors.blend(30, t), colors.ok);
      expect(colors.blend(60, t), colors.ok); // below the ramp (75 - 15)
      expect(colors.blend(75, t), colors.warn);
      expect(colors.blend(95, t), colors.crit);
      expect(colors.blend(null, t), colors.ok);
      final mid = colors.blend(82.5, t);
      expect(mid, isNot(colors.warn));
      expect(mid, isNot(colors.crit));
      expect(colors.of(Level.critical), colors.crit);
    });

    test('PRD defaults and JSON', () {
      const d = Thresholds();
      expect((d.cpuTemp.warn, d.cpuTemp.crit), (75, 90));
      expect((d.gpuTemp.warn, d.gpuTemp.crit), (75, 85));
      expect((d.load.warn, d.load.crit), (80, 95));
      expect((d.driveUsage.warn, d.driveUsage.crit), (85, 95));
      expect((d.ssdTemp.warn, d.ssdTemp.crit), (55, 70));
      final custom = d.copyWith(cpuTemp: const Limits(70, 80));
      final back = Thresholds.fromJson(jsonDecode(jsonEncode(custom.toJson())) as Map<String, dynamic>);
      expect(back.cpuTemp.crit, 80);
      // Invalid (warn > crit) falls back to the default.
      expect(Thresholds.fromJson({'cpu_temp': [95, 80]}).cpuTemp.crit, 90);
    });
  });

  group('history buffer', () {
    test('keeps the newest samples', () {
      final h = HistoryBuffer(3);
      for (final v in [1.0, 2.0, null, 4.0]) {
        h.add(v);
      }
      expect(h.last(), [2.0, null, 4.0]);
      expect(h.last(2), [null, 4.0]);
      expect(h.last(10), [2.0, null, 4.0]);
      expect(h.latest, 4.0);
      expect(h.maxOf(), 4.0);
      expect(h.length, 3);
    });

    test('History creates series on demand and clears', () {
      final h = History(capacity: 5)..add('a', 1);
      expect(h['a'].latest, 1);
      expect(h['b'].isEmpty, isTrue);
      h.clear();
      expect(h['a'].isEmpty, isTrue);
    });
  });

  group('alerts', () {
    final now = DateTime(2026, 12, 10, 12);
    const th = Thresholds();

    test('fires once a critical value has held for 10 s', () {
      final e = AlertEvaluator();
      final hot = fullSnapshot(cpuTemp: 95);
      expect(e.update(hot, th, TempUnit.celsius, now), isEmpty);
      expect(e.update(hot, th, TempUnit.celsius, now.add(const Duration(seconds: 9))), isEmpty);
      final fired = e.update(hot, th, TempUnit.celsius, now.add(const Duration(seconds: 10)));
      expect(fired.map((a) => a.key), ['cpu.temp']);
      expect(fired.single.body, contains('95°C'));
    });

    test('a dip below critical restarts the 10 s hold', () {
      final e = AlertEvaluator();
      e.update(fullSnapshot(cpuTemp: 95), th, TempUnit.celsius, now);
      e.update(fullSnapshot(cpuTemp: 80), th, TempUnit.celsius, now.add(const Duration(seconds: 5)));
      expect(e.update(fullSnapshot(cpuTemp: 95), th, TempUnit.celsius, now.add(const Duration(seconds: 12))), isEmpty);
      expect(
        e.update(fullSnapshot(cpuTemp: 95), th, TempUnit.celsius, now.add(const Duration(seconds: 22))).length,
        1,
      );
    });

    test('5-minute cooldown per alert', () {
      final e = AlertEvaluator();
      final hot = fullSnapshot(cpuTemp: 95);
      var fired = 0;
      for (var s = 0; s <= 600; s++) {
        fired += e.update(hot, th, TempUnit.celsius, now.add(Duration(seconds: s))).length;
      }
      // At 10 s, 310 s (cooldown over) and 610 s would be next: 2 within 600 s.
      expect(fired, 2);
    });

    test('drive usage, GPU load and SSD temperature are watched too', () {
      final e = AlertEvaluator();
      final s = fullSnapshot(driveUsed: 990000000000);
      e.update(s, th, TempUnit.celsius, now);
      final keys = e.update(s, th, TempUnit.celsius, now.add(const Duration(seconds: 10))).map((a) => a.key).toSet();
      expect(keys, contains('drive.C:\\'));
      expect(keys, isNot(contains('gpu0.load'))); // 88% is only a warning
      expect(keys, isNot(contains('cpu.temp')));
    });

    test('nulls never alert', () {
      final e = AlertEvaluator();
      e.update(sparseSnapshot(), th, TempUnit.celsius, now);
      expect(e.update(sparseSnapshot(), th, TempUnit.celsius, now.add(const Duration(minutes: 1))), isEmpty);
    });
  });

  group('connection policy', () {
    test('backoff 1, 2, 4, 8, then 15 s', () {
      expect([for (var i = 0; i < 7; i++) backoffDelay(i).inSeconds], [1, 2, 4, 8, 15, 15, 15]);
    });

    test('stale after 3 s, or two intervals when longer', () {
      expect(staleAfter(1000), const Duration(seconds: 3));
      expect(staleAfter(250), const Duration(seconds: 3));
      expect(staleAfter(5000), const Duration(seconds: 10));
      final t0 = DateTime(2026);
      final s = LinkState(lastMessageAt: t0);
      expect(s.isStale(t0.add(const Duration(seconds: 3)), 1000), isFalse);
      expect(s.isStale(t0.add(const Duration(milliseconds: 3100)), 1000), isTrue);
      expect(const LinkState().isStale(t0, 1000), isTrue);
    });
  });

  group('settings', () {
    test('JSON round trip keeps everything', () {
      final s = const AppSettings().copyWith(
        theme: ThemeId.retro,
        accents: {ThemeId.retro: 0xFFFFB000},
        tempUnit: TempUnit.fahrenheit,
        rateUnit: RateUnit.bits,
        intervalMs: 500,
        cardOrder: [CardId.storage, ...CardId.values.where((c) => c != CardId.storage)],
        hiddenCards: {CardId.fans},
        alertNotify: true,
        media: const MediaSettings(
          mode: MediaMode.background,
          items: [MediaItem(id: '1', source: '/data/a.gif', fit: MediaFit.fill)],
          rotateMinutes: 10,
          shuffle: true,
          bgBlur: 12,
        ),
      );
      final back = AppSettings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(back.theme, ThemeId.retro);
      expect(back.accents[ThemeId.retro], 0xFFFFB000);
      expect(back.tempUnit, TempUnit.fahrenheit);
      expect(back.rateUnit, RateUnit.bits);
      expect(back.intervalMs, 500);
      expect(back.cardOrder.first, CardId.storage);
      expect(back.hiddenCards, {CardId.fans});
      expect(back.alertNotify, isTrue);
      expect(back.media.mode, MediaMode.background);
      expect(back.media.items.single.fit, MediaFit.fill);
      expect(back.media.rotateMinutes, 10);
      expect(back.media.bgBlur, 12);
    });

    test('unknown or missing values fall back to defaults; new cards are added', () {
      final s = AppSettings.fromJson({
        'theme': 'vaporwave',
        'interval_ms': 50,
        'card_order': ['network', 'bogus', 'cpu'],
      });
      expect(s.theme, ThemeId.neon);
      expect(s.intervalMs, 250);
      expect(s.cardOrder.first, CardId.network);
      expect(s.cardOrder.indexOf(CardId.network), lessThan(s.cardOrder.indexOf(CardId.cpu)));
      expect(s.cardOrder.toSet(), CardId.values.toSet());
      // A card new in this version goes after the card it follows by default.
      final old = AppSettings.fromJson({
        'card_order': ['memory', 'cpu', 'gpu', 'temp_history', 'storage', 'network', 'disk_activity', 'fans', 'media']
            .map((n) => n == 'temp_history' ? 'tempHistory' : n == 'disk_activity' ? 'diskActivity' : n)
            .toList(),
      });
      expect(old.cardOrder.indexOf(CardId.loadHistory), old.cardOrder.indexOf(CardId.tempHistory) + 1);
      expect(old.cardOrder.first, CardId.memory);
    });

    test('card sizes: defaults, round trip, junk ignored', () {
      const d = AppSettings();
      expect(d.sizeOf(CardId.cpu), CardSize.small);
      expect(d.sizeOf(CardId.loadHistory), CardSize.wide);
      final s = d.copyWith(cardSizes: {CardId.cpu: CardSize.tall, CardId.network: CardSize.small}, loadHistoryLong: true);
      final back = AppSettings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(back.sizeOf(CardId.cpu), CardSize.tall);
      expect(back.sizeOf(CardId.network), CardSize.small);
      expect(back.loadHistoryLong, isTrue);
      final junk = AppSettings.fromJson({
        'card_sizes': {'cpu': 'huge', 'bogus': 'wide', 'gpu': 'wide'},
      });
      expect(junk.cardSizes, {CardId.gpu: CardSize.wide});
    });

    test('display settings round trip and defaults', () {
      final s = const AppSettings().copyWith(
        display: const DisplaySettings(
          layout: DisplayLayout.glance,
          cards: [CardId.network, CardId.cpu],
          columns: 2,
          orientation: OrientationLock.landscape,
          pixelShift: false,
          dim: 0.3,
          startOnLaunch: true,
        ),
      );
      final back = AppSettings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>).display;
      expect(back.layout, DisplayLayout.glance);
      expect(back.cards, [CardId.network, CardId.cpu]);
      expect((back.columns, back.orientation, back.pixelShift, back.dim, back.startOnLaunch),
          (2, OrientationLock.landscape, false, 0.3, true));
      // Settings saved before display mode existed get the defaults.
      expect(AppSettings.fromJson({}).display.cards, const DisplaySettings().cards);
      final odd = DisplaySettings.fromJson({'cards': ['cpu', 'bogus', 'cpu'], 'columns': 9, 'dim': 5});
      expect(odd.cards, [CardId.cpu]);
      expect(odd.columns, 4);
      expect(odd.dim, 0.7);
    });

    test('GPU keys tell identical models apart; hidden GPUs round-trip', () {
      expect(gpuKeys(['RTX 3070', 'Intel UHD', 'RTX 3070', null, ' ']),
          ['RTX 3070', 'Intel UHD', 'RTX 3070 #2', 'GPU', 'GPU #2']);
      expect(shownGpuIndices(['RTX 3070', 'Intel UHD', 'RTX 3070'], {'Intel UHD', 'RTX 3070 #2'}), [0]);
      expect(shownGpuIndices(['A', 'B'], const {}), [0, 1]);

      final s = const AppSettings(hiddenGpus: {'Intel UHD'})
          .copyWith(display: const DisplaySettings(hiddenGpus: {'RTX 3070'}));
      final back = AppSettings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(back.hiddenGpus, {'Intel UHD'});
      expect(back.display.hiddenGpus, {'RTX 3070'});
      final f = const AppSettings(focus: {CardId.cpu: CardFocus.load})
          .copyWith(display: const DisplaySettings(focus: {CardId.gpu: CardFocus.load}));
      final fb = AppSettings.fromJson(jsonDecode(jsonEncode(f.toJson())) as Map<String, dynamic>);
      expect(fb.focus, {CardId.cpu: CardFocus.load});
      expect(fb.display.focus, {CardId.gpu: CardFocus.load});
      // Only CPU and GPU have a main number to choose; junk is dropped.
      expect(DisplaySettings.fromJson({'focus': {'memory': 'load', 'cpu': 'bogus', 'gpu': 'temp'}}).focus,
          {CardId.gpu: CardFocus.temp});
      // Settings saved by 1.0.0 have no hidden GPUs.
      expect(AppSettings.fromJson({}).hiddenGpus, isEmpty);
      expect(AppSettings.fromJson({}).display.hiddenGpus, isEmpty);
    });

    test('media card is visible only in card mode', () {
      const s = AppSettings();
      expect(s.visibleCards, isNot(contains(CardId.media)));
      expect(s.copyWith(media: const MediaSettings(mode: MediaMode.card)).visibleCards, contains(CardId.media));
      expect(s.copyWith(hiddenCards: {CardId.cpu}).visibleCards, isNot(contains(CardId.cpu)));
    });
  });

  group('layout and playlist', () {
    test('columns by width', () {
      expect(columnsForWidth(390), 2);
      expect(columnsForWidth(800), 3);
      expect(columnsForWidth(1400), 4);
    });

    GridEntry e(String k, [CardSize size = CardSize.small]) =>
        GridEntry(key: ValueKey(k), child: const SizedBox(), size: size);
    List<List<List<String>>> keys(List<List<GridCell>> bands) => [
          for (final b in bands)
            [
              for (final c in b) [for (final g in c.entries) (g.key as ValueKey).value as String],
            ],
        ];

    test('bands keep the order: small cards pair up, wide cards take the row on a phone', () {
      final entries = [e('cpu'), e('gpu'), e('temps', CardSize.wide), e('mem'), e('net', CardSize.wide), e('fans')];
      expect(keys(planBands(entries, 2)), [
        [['cpu'], ['gpu']],
        [['temps']],
        [['mem']],
        [['net']],
        [['fans']],
      ]);
      // Wider: a wide card spans two of the columns.
      final four = planBands(entries, 4);
      expect(keys(four), [
        [['cpu'], ['gpu'], ['temps']],
        [['mem'], ['net'], ['fans']],
      ]);
      expect(four[0][2].span, 2);
    });

    test('the two small cards after a tall one stack beside it', () {
      final entries = [e('cpu', CardSize.tall), e('mem'), e('fans'), e('gpu'), e('disk')];
      expect(keys(planBands(entries, 2)), [
        [['cpu'], ['mem', 'fans']],
        [['gpu'], ['disk']],
      ]);
      // Two small wide cards stack too; a tall card never stacks.
      expect(keys(planBands([e('a', CardSize.tall), e('b', CardSize.wide), e('c', CardSize.wide)], 3)), [
        [['a'], ['b', 'c']],
      ]);
      expect(keys(planBands([e('a', CardSize.tall), e('b'), e('c', CardSize.tall)], 2)), [
        [['a'], ['b']],
        [['c']],
      ]);
      // Two short cards stack, anywhere.
      expect(keys(planBands([e('cpu'), e('t', CardSize.short), e('l', CardSize.short), e('m', CardSize.short)], 2)), [
        [['cpu'], ['t', 'l']],
        [['m']],
      ]);
    });

    test('display mode columns: portrait stacks, landscape spreads', () {
      expect(displayColumns(1, const Size(400, 800)), 1);
      expect(displayColumns(2, const Size(400, 850)), 1); // portrait phone, 2 cards: one above the other
      expect(displayColumns(4, const Size(400, 850)), 2); // 2 x 2
      expect(displayColumns(4, const Size(900, 400)), 4); // landscape phone: one row
      expect(displayColumns(3, const Size(900, 400)), 3);
      expect(displayColumns(6, const Size(1280, 800)), 3); // tablet: 3 x 2
      expect(displayColumns(9, const Size(400, 850)), 3); // 3 x 3
    });

    test('display mode packing: a tall card leaves its column to the cards after it', () {
      // Tall CPU, then memory and GPU stacked beside it.
      expect(packCells(const [(1, 2), (1, 1), (1, 1)], 2), const [(0, 0, 1, 2), (1, 0, 1, 1), (1, 1, 1, 1)]);
      // A wide card goes to the first row with room; a later small card fills the gap before it.
      final p = packCells(const [(1, 1), (2, 1), (1, 1)], 2);
      expect(p, const [(0, 0, 1, 1), (0, 1, 2, 1), (1, 0, 1, 1)]);
      expect(packedRows(p), 2);
      // Too wide for the grid: narrowed.
      expect(packCells(const [(2, 1)], 1), const [(0, 0, 1, 1)]);
      // Columns (spans in half rows): a tall card next to two small ones is a 2 x 2 grid on a
      // landscape phone.
      expect(displayColumnsFor(const [(1, 4), (1, 2), (1, 2)], const Size(900, 400)), 2);
      // All one-cell: same as before.
      expect(displayColumnsFor(List.filled(4, kOneCell), const Size(900, 400)), 4);
      // Two short cards share a column: CPU, GPU and the two histories make one row of 3.
      expect(displayColumnsFor(const [(1, 2), (1, 2), (1, 1), (1, 1)], const Size(900, 400)), 3);
      expect(packCells(const [(1, 2), (1, 2), (1, 1), (1, 1)], 3).last, (2, 1, 1, 1));
    });

    test('display sizes round trip', () {
      const d = DisplaySettings(sizes: {CardId.cpu: CardSize.tall, CardId.network: CardSize.wide});
      final back = DisplaySettings.fromJson(jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>);
      expect(back.sizes, d.sizes);
      expect(back.sizeOf(CardId.memory), CardSize.small);
      expect(DisplaySettings.fromJson({'sizes': {'cpu': 'giant'}}).sizes, isEmpty);
    });

    test('Glance clock and date', () {
      expect(formatClock(DateTime(2026, 12, 10, 14, 32), use24h: true), '14:32');
      expect(formatClock(DateTime(2026, 12, 10, 14, 32), use24h: false), '2:32');
      expect(formatClock(DateTime(2026, 12, 10, 0, 5), use24h: false), '12:05');
      expect(formatClock(DateTime(2026, 12, 10, 7, 5), use24h: true), '07:05');
      expect(formatDate(DateTime(2026, 12, 10)), 'Thu 10 Dec');
    });

    test('playlist order and shuffle', () {
      expect(nextMediaIndex(0, 3, shuffle: false), 1);
      expect(nextMediaIndex(2, 3, shuffle: false), 0);
      expect(nextMediaIndex(0, 1, shuffle: true), 0);
      final r = math.Random(1);
      for (var i = 0; i < 50; i++) {
        final n = nextMediaIndex(1, 3, shuffle: true, random: r);
        expect(n, isNot(1));
        expect(n, inInclusiveRange(0, 2));
      }
    });
  });
}
