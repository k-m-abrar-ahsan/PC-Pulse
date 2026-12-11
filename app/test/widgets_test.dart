import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pcpulse/models/agent_endpoint.dart';
import 'package:pcpulse/models/snapshot.dart';
import 'package:pcpulse/screens/dashboard_screen.dart';
import 'package:pcpulse/screens/settings_screen.dart';
import 'package:pcpulse/services/agent_connection.dart';
import 'package:pcpulse/state/app_settings.dart';
import 'package:pcpulse/state/history.dart';
import 'package:pcpulse/state/providers.dart';
import 'package:pcpulse/theme/pulse_theme.dart';
import 'package:pcpulse/util/format.dart';
import 'package:pcpulse/widgets/ambient_view.dart';
import 'package:pcpulse/widgets/card_options.dart';
import 'package:pcpulse/widgets/cards.dart';
import 'package:pcpulse/widgets/dash_card.dart';
import 'package:pcpulse/widgets/dashboard_grid.dart';
import 'package:pcpulse/widgets/display_view.dart';
import 'package:pcpulse/widgets/gauges.dart';
import 'package:pcpulse/widgets/glance_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

DashData demoData({Snapshot? snapshot, AppSettings settings = const AppSettings(), bool stale = false}) {
  final s = snapshot ?? fullSnapshot();
  final h = History();
  for (var i = 0; i < 60; i++) {
    h
      ..add(Series.cpuTemp, 50.0 + i % 10)
      ..add(Series.cpuLoad, 20.0 + i % 30)
      ..add(Series.gpuLoad(0), 40.0 + i % 20)
      ..add(Series.gpuTemp(0), 60.0 + i % 7)
      ..add(Series.netDown, 1000.0 * i)
      ..add(Series.netUp, 100.0 * i)
      ..add(Series.diskRead, 5000.0 * (i % 5))
      ..add(Series.diskWrite, 2000.0 * (i % 3));
  }
  return DashData(snapshot: s, history: h, settings: settings, stale: stale);
}

Widget host(Widget child, {ThemeId theme = ThemeId.neon, double width = 420}) => MaterialApp(
      theme: PulseTheme.build(theme).toThemeData(),
      home: Scaffold(
        body: SingleChildScrollView(child: Center(child: SizedBox(width: width, child: child))),
      ),
    );

void main() {
  group('cards with demo data', () {
    testWidgets('CPU card', (tester) async {
      await tester.pumpWidget(host(CpuCard(data: demoData())));
      expect(find.text('CPU'), findsOneWidget);
      expect(find.text('61°C'), findsOneWidget);
      // Load is listed with the stats when temperature is the main number.
      expect(find.text('LOAD'), findsOneWidget);
      expect(find.text('38%'), findsOneWidget);
      expect(find.text('4.45 GHz'), findsOneWidget);
      expect(find.text('72 W'), findsOneWidget);
      expect(find.text('AMD Ryzen 7 5800X'), findsOneWidget);
      expect(find.text('CRITICAL'), findsNothing);
    });

    testWidgets('CPU card critical shows icon and text, not just colour', (tester) async {
      await tester.pumpWidget(host(CpuCard(data: demoData(snapshot: fullSnapshot(cpuTemp: 96)))));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('CRITICAL'), findsOneWidget);
      expect(find.byIcon(Icons.warning_rounded), findsWidgets);
      expect(find.byType(Pulse), findsOneWidget);
    });

    testWidgets('CPU card with load as the main number', (tester) async {
      await tester.pumpWidget(host(CpuCard(
        data: demoData(settings: const AppSettings(focus: {CardId.cpu: CardFocus.load})),
      )));
      expect(find.text('38%'), findsOneWidget);
      // The temperature moves to the stats, beside clock and power.
      expect(find.text('TEMP'), findsOneWidget);
      expect(find.text('61°C'), findsOneWidget);
      expect(find.text('LOAD'), findsNothing);
      // An explicit focus (display mode's) wins over the dashboard's setting.
      await tester.pumpWidget(host(CpuCard(
        data: demoData(settings: const AppSettings(focus: {CardId.cpu: CardFocus.load})),
        focus: CardFocus.temp,
      )));
      await tester.pump(const Duration(seconds: 2)); // let the numbers finish animating
      expect(find.text('LOAD'), findsOneWidget);
      expect(find.text('38%'), findsOneWidget);
      expect(find.text('TEMP'), findsNothing);
    });

    testWidgets('GPU card with load as the main number', (tester) async {
      await tester.pumpWidget(host(GpuCard(
        data: demoData(settings: const AppSettings(focus: {CardId.gpu: CardFocus.load})),
        index: 0,
      )));
      expect(find.text('88%'), findsOneWidget);
      expect(find.text('TEMP'), findsOneWidget);
      expect(find.text('67°C'), findsOneWidget);
      expect(find.text('HIGH'), findsOneWidget); // the load's level, now the main number
    });

    testWidgets('Cards settings: main number per card, without overflow on a small phone', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(overrides: [sharedPrefsProvider.overrideWithValue(prefs)]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: PulseTheme.build(ThemeId.neon).toThemeData(), home: const CardsScreen()),
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('Main number'), findsNWidgets(2)); // CPU and GPU only
      await tester.tap(find.text('Load').first);
      await tester.pump();
      expect(container.read(settingsProvider).focus, {CardId.cpu: CardFocus.load});
    });

    testWidgets('CPU card in °F', (tester) async {
      await tester.pumpWidget(host(CpuCard(
        data: demoData(settings: const AppSettings(tempUnit: TempUnit.fahrenheit)),
      )));
      expect(find.text('142°F'), findsOneWidget);
    });

    testWidgets('CPU card without temperature shows a dash hint', (tester) async {
      await tester.pumpWidget(host(CpuCard(data: demoData(snapshot: sparseSnapshot()))));
      expect(find.text('Temperature unavailable'), findsOneWidget);
      expect(find.text('12%'), findsOneWidget);
      expect(find.text(kDash), findsNWidgets(2)); // clock and power
    });

    testWidgets('CPU card marks an approximate temperature', (tester) async {
      final json = fullSnapshotJson()..['capabilities'] = ['cpu_temp', 'cpu_temp_approx'];
      await tester.pumpWidget(host(CpuCard(data: demoData(snapshot: Snapshot.fromJson(json)))));
      expect(find.text('61°C'), findsOneWidget);
      expect(find.text('Approximate temperature'), findsOneWidget);
      await tester.pumpWidget(host(CpuCard(data: demoData())));
      expect(find.text('Approximate temperature'), findsNothing);
    });

    testWidgets('GPU card', (tester) async {
      await tester.pumpWidget(host(GpuCard(data: demoData(), index: 0)));
      expect(find.text('GPU'), findsOneWidget);
      expect(find.text('67°C'), findsOneWidget);
      expect(find.text('LOAD'), findsOneWidget);
      expect(find.text('88%'), findsOneWidget);
      expect(find.text('6.0 GB / 8.0 GB'), findsOneWidget);
      expect(find.text('1650 RPM · 55%'), findsOneWidget);
      expect(find.text('80°C'), findsOneWidget); // hotspot 79.5
      expect(find.text('HIGH'), findsOneWidget); // 88% load is a warning
    });

    testWidgets('temperature history', (tester) async {
      var toggled = false;
      await tester.pumpWidget(host(TempHistoryCard(data: demoData(), onToggleRange: () => toggled = true)));
      expect(find.text('TEMPERATURE'), findsOneWidget);
      expect(find.text('60 S'), findsOneWidget);
      expect(find.text('60 s ago'), findsOneWidget);
      await tester.tap(find.text('60 S'));
      expect(toggled, isTrue);
      await tester.pumpWidget(host(TempHistoryCard(
        data: demoData(settings: const AppSettings(tempHistoryLong: true)),
      )));
      expect(find.text('5 MIN'), findsOneWidget);
    });

    testWidgets('load history', (tester) async {
      var toggled = false;
      await tester.pumpWidget(host(LoadHistoryCard(data: demoData(), onToggleRange: () => toggled = true)));
      expect(find.text('LOAD'), findsOneWidget);
      expect(find.text('0 – 100%'), findsOneWidget);
      await tester.tap(find.text('60 S'));
      expect(toggled, isTrue);
      await tester.pumpWidget(host(LoadHistoryCard(data: demoData(settings: const AppSettings(loadHistoryLong: true)))));
      expect(find.text('5 MIN'), findsOneWidget);
    });

    testWidgets('memory', (tester) async {
      await tester.pumpWidget(host(MemoryCard(data: demoData())));
      expect(find.text('39%'), findsOneWidget);
      expect(find.text('12.5 GB / 32.0 GB'), findsOneWidget);
      expect(find.text('Swap 0 B / 4.0 GB'), findsOneWidget);
    });

    testWidgets('storage with SSD health and a nearly full drive', (tester) async {
      await tester.pumpWidget(host(StorageCard(data: demoData())));
      expect(find.text('C:  System'), findsOneWidget);
      expect(find.text('D:  Games'), findsOneWidget);
      expect(find.text('Life 97%'), findsOneWidget);
      expect(find.text('44°C'), findsOneWidget);
      expect(find.text('92%'), findsOneWidget); // D: is 92% full: warning
      expect(find.text('HIGH'), findsOneWidget);
    });

    testWidgets('storage without health data hints at the warning', (tester) async {
      await tester.pumpWidget(host(StorageCard(data: demoData(snapshot: sparseSnapshot()))));
      expect(find.text('SSD health unavailable'), findsOneWidget);
    });

    testWidgets('network in bytes and bits', (tester) async {
      await tester.pumpWidget(host(NetworkCard(data: demoData())));
      expect(find.text('2.3 MB/s'), findsOneWidget);
      expect(find.text('80.0 KB/s'), findsOneWidget);
      await tester.pumpWidget(host(NetworkCard(data: demoData(settings: const AppSettings(rateUnit: RateUnit.bits)))));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('19.7 Mb/s'), findsOneWidget);
    });

    testWidgets('disk activity sums the physical disks', (tester) async {
      await tester.pumpWidget(host(DiskActivityCard(data: demoData())));
      expect(find.text('1.0 MB/s'), findsOneWidget);
      expect(find.text('512 KB/s'), findsOneWidget);
    });

    testWidgets('fans', (tester) async {
      await tester.pumpWidget(host(FansCard(data: demoData())));
      expect(find.text('CPU Fan'), findsOneWidget);
      expect(find.text('1100 RPM'), findsOneWidget);
    });

    testWidgets('stale cards are dimmed and labelled', (tester) async {
      await tester.pumpWidget(host(MemoryCard(data: demoData(stale: true))));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('STALE'), findsOneWidget);
      final opacity = tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first);
      expect(opacity.opacity, lessThan(1));
    });

    for (final theme in ThemeId.values) {
      testWidgets('all cards render in the ${theme.name} theme on a phone and a tablet', (tester) async {
        for (final width in [180.0, 420.0]) {
          final d = demoData();
          await tester.pumpWidget(host(
            Column(children: [
              CpuCard(data: d),
              GpuCard(data: d, index: 0),
              TempHistoryCard(data: d),
              LoadHistoryCard(data: d),
              MemoryCard(data: d),
              StorageCard(data: d),
              NetworkCard(data: d),
              DiskActivityCard(data: d),
              FansCard(data: d),
            ]),
            theme: theme,
            width: width,
          ));
          expect(tester.takeException(), isNull);
        }
      });
    }

    testWidgets('large system font (130%) still lays out', (tester) async {
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
        child: host(Column(children: [CpuCard(data: demoData()), StorageCard(data: demoData())]), width: 190),
      ));
      expect(tester.takeException(), isNull);
    });
  });

  group('dashboard', () {
    test('entries follow order and visibility; one card per GPU; fans hidden without fans', () {
      final two = fullSnapshotJson();
      two['gpus'] = [...(two['gpus'] as List), {'name': 'iGPU'}];
      final d = demoData(
        snapshot: Snapshot.fromJson(two),
        settings: const AppSettings(hiddenCards: {CardId.memory}),
      );
      final keys = buildDashboardEntries(d).map((e) => (e.key as ValueKey).value).toList();
      expect(keys, ['cpu', 'gpu0', 'gpu1', 'temps', 'loads', 'storage', 'net', 'disk', 'fans']);
      // Hidden GPUs: the dashboard's own choice, or display mode's when passed.
      final hideIgpu = demoData(snapshot: Snapshot.fromJson(two), settings: const AppSettings(hiddenGpus: {'iGPU'}));
      expect(buildDashboardEntries(hideIgpu, ids: const [CardId.gpu]).map((e) => (e.key as ValueKey).value), ['gpu0']);
      expect(
        buildDashboardEntries(hideIgpu, ids: const [CardId.gpu], hiddenGpus: {'NVIDIA GeForce RTX 3070'})
            .map((e) => (e.key as ValueKey).value),
        ['gpu1'],
      );
      // Display mode's focus map: a card it leaves out shows temperature, whatever the
      // dashboard's setting.
      final cpu = buildDashboardEntries(
        demoData(settings: const AppSettings(focus: {CardId.cpu: CardFocus.load})),
        ids: const [CardId.cpu],
        focus: const {},
      ).single.child as CpuCard;
      expect(cpu.focus, CardFocus.temp);
      final sparse = buildDashboardEntries(demoData(snapshot: sparseSnapshot()));
      expect(sparse.map((e) => (e.key as ValueKey).value), isNot(contains('fans')));
      expect(sparse.map((e) => (e.key as ValueKey).value), isNot(contains('gpu0')));
    });

    for (final size in CardSize.values) {
      testWidgets('every card laid out ${size.name} on a phone, stretched to its band', (tester) async {
        final d = demoData(settings: AppSettings(cardSizes: {for (final c in CardId.values) c: size}));
        await tester.pumpWidget(host(
          SingleChildScrollView(child: GridBody(entries: buildDashboardEntries(d), columns: 2)),
          width: 392,
        ));
        expect(tester.takeException(), isNull);
        // Cards in a band share its height.
        final cpu = tester.getSize(find.byType(CpuCard));
        final gpu = tester.getSize(find.byType(GpuCard));
        if (size == CardSize.small) expect(cpu.height, gpu.height);
        if (size == CardSize.wide) expect(cpu.width, greaterThan(350));
      });
    }

    testWidgets('a tall card is as tall as the two cards stacked beside it', (tester) async {
      final d = demoData(
        settings: const AppSettings(
          cardOrder: [CardId.cpu, CardId.memory, CardId.fans],
          cardSizes: {CardId.cpu: CardSize.tall},
        ),
      );
      await tester.pumpWidget(host(
        SingleChildScrollView(child: GridBody(entries: buildDashboardEntries(d, ids: d.settings.cardOrder), columns: 2)),
        width: 392,
      ));
      expect(tester.takeException(), isNull);
      final cpu = tester.getRect(find.byType(CpuCard));
      final mem = tester.getRect(find.byType(MemoryCard));
      final fans = tester.getRect(find.byType(FansCard));
      expect(mem.left, greaterThan(cpu.right));
      expect(fans.top, greaterThan(mem.bottom));
      expect(cpu.top, mem.top);
      expect(cpu.bottom, fans.bottom);
    });

    testWidgets('edit mode: long-press starts it; size and hide buttons report the card', (tester) async {
      var started = false;
      final resized = <(CardId, CardSize)>[];
      final hidden = <CardId>[];
      Widget grid(bool active) => host(
            SingleChildScrollView(
              child: GridBody(
                entries: buildDashboardEntries(demoData(), ids: const [CardId.cpu, CardId.memory]),
                columns: 2,
                editing: GridEditing(
                  active: active,
                  onStart: () => started = true,
                  onMove: (_, _) {},
                  onResize: (c, z) => resized.add((c, z)),
                  onHide: hidden.add,
                ),
              ),
            ),
            width: 392,
          );
      await tester.pumpWidget(grid(false));
      await tester.longPress(find.byType(MemoryCard));
      expect(started, isTrue);
      await tester.pumpWidget(grid(true));
      expect(find.byTooltip('Card size'), findsNWidgets(2));
      await tester.tap(find.byTooltip('Card size').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tall').last);
      await tester.pumpAndSettle();
      expect(resized, [(CardId.cpu, CardSize.tall)]);
      await tester.tap(find.byTooltip('Hide card').last);
      expect(hidden, [CardId.memory]);
    });

    testWidgets('live dashboard from a (fake) connection', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const pc = PairedPc(name: 'GAMING-PC', host: '10.0.0.2', port: 8765, pin: '123456');
      late FakeConnection conn;
      await tester.pumpWidget(ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          connectionFactoryProvider.overrideWithValue((pc, interval, onState, onSnapshot) {
            return conn = FakeConnection(pc: pc, onState: onState, onSnapshot: onSnapshot);
          }),
        ],
        child: MaterialApp(
          theme: PulseTheme.build(ThemeId.neon).toThemeData(),
          home: const DashboardScreen(pc: pc),
        ),
      ));
      await tester.pump(); // first frame starts the connection
      await tester.pump();
      expect(find.text('GAMING-PC'), findsOneWidget);
      expect(find.textContaining('Live'), findsOneWidget);
      expect(find.textContaining('12 ms'), findsOneWidget);
      expect(find.text('CPU'), findsOneWidget);

      // Disconnect: the banner appears and the dot turns red.
      conn.drop();
      await tester.pump();
      expect(find.textContaining('Reconnecting'), findsOneWidget);
      expect(find.textContaining('Disconnected'), findsOneWidget);

      // Wrong PIN takes over the screen.
      conn.wrongPin();
      await tester.pump();
      expect(find.text('Wrong PIN'), findsOneWidget);
      expect(find.text('Enter PIN'), findsOneWidget);

      await tester.pumpWidget(const SizedBox()); // dispose timers
    });

    testWidgets('display mode: chosen cards only, no header; tap shows Exit', (tester) async {
      var exited = false;
      var edited = false;
      final d = demoData();
      await tester.pumpWidget(MaterialApp(
        theme: PulseTheme.build(ThemeId.neon).toThemeData(),
        home: DisplayView(
          entries: buildDashboardEntries(d, ids: const [CardId.cpu, CardId.memory]),
          settings: const DisplaySettings(),
          title: 'GAMING-PC',
          status: 'Live',
          live: true,
          onExit: () => exited = true,
          onEdit: () => edited = true,
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(find.text('CPU'), findsOneWidget);
      expect(find.text('MEMORY'), findsOneWidget);
      expect(find.text('NETWORK'), findsNothing);
      expect(find.byIcon(Icons.more_vert), findsNothing);
      // The cards fill the screen: scaled up from their natural width.
      // (getRect includes the FittedBox scale; getSize would not.)
      final cpu = tester.getRect(find.byType(CpuCard));
      expect(cpu.height, greaterThan(450)); // ~349 natural, on a 800 x 600 test screen
      expect(cpu.bottom, lessThanOrEqualTo(600)); // and nothing runs off the screen

      await tester.tapAt(const Offset(400, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('GAMING-PC  ·  Live'), findsOneWidget);
      await tester.tap(find.text('Edit'));
      expect(edited, isTrue);
      await tester.tap(find.text('Exit'));
      expect(exited, isTrue);

      // Controls hide again by themselves.
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getTopLeft(find.text('Exit')).dy, lessThan(0));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('display mode: gauges in a row are the same size and line up', (tester) async {
      for (final size in [const Size(915, 412), const Size(412, 915)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(MaterialApp(
          theme: PulseTheme.build(ThemeId.neon).toThemeData(),
          home: DisplayView(
            entries: buildDashboardEntries(demoData(), ids: const [CardId.cpu, CardId.gpu, CardId.memory, CardId.network]),
            settings: const DisplaySettings(pixelShift: false),
            title: 'PC',
            status: 'Live',
            live: true,
            onExit: () {},
            onEdit: () {},
          ),
        ));
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull);
        final gauges = tester.widgetList(find.byType(RadialGauge)).map((w) => tester.getRect(find.byWidget(w))).toList();
        expect(gauges.length, 3);
        for (final g in gauges) {
          expect(g.width, closeTo(gauges.first.width, 0.5), reason: 'same size');
        }
        // Gauges sharing a row share a top edge.
        final rows = <double, List<Rect>>{};
        for (final g in gauges) {
          rows.putIfAbsent((g.top / 50).roundToDouble(), () => []).add(g);
        }
        for (final row in rows.values) {
          for (final g in row) {
            expect(g.top, closeTo(row.first.top, 0.5), reason: 'aligned');
          }
        }
      }
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('display mode: a tall card fills one column, two cards stack beside it', (tester) async {
      tester.view.physicalSize = const Size(915, 412);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(MaterialApp(
        theme: PulseTheme.build(ThemeId.neon).toThemeData(),
        home: DisplayView(
          entries: buildDashboardEntries(
            demoData(),
            ids: const [CardId.cpu, CardId.memory, CardId.network],
            sizes: const {CardId.cpu: CardSize.tall},
          ),
          settings: const DisplaySettings(pixelShift: false),
          title: 'PC',
          status: 'Live',
          live: true,
          onExit: () {},
          onEdit: () {},
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      final cpu = tester.getRect(find.byType(CpuCard));
      final mem = tester.getRect(find.byType(MemoryCard));
      final net = tester.getRect(find.byType(NetworkCard));
      expect(mem.left, greaterThan(cpu.right));
      expect(net.top, greaterThan(mem.bottom));
      expect(cpu.top, closeTo(mem.top, 0.5));
      expect(cpu.bottom, closeTo(net.bottom, 0.5));
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('display mode: two short cards share a column', (tester) async {
      tester.view.physicalSize = const Size(915, 412);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(MaterialApp(
        theme: PulseTheme.build(ThemeId.neon).toThemeData(),
        home: DisplayView(
          entries: buildDashboardEntries(
            demoData(),
            ids: const [CardId.cpu, CardId.gpu, CardId.tempHistory, CardId.loadHistory],
            sizes: const {CardId.tempHistory: CardSize.short, CardId.loadHistory: CardSize.short},
          ),
          settings: const DisplaySettings(pixelShift: false),
          title: 'PC',
          status: 'Live',
          live: true,
          onExit: () {},
          onEdit: () {},
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      final cpu = tester.getRect(find.byType(CpuCard));
      final temps = tester.getRect(find.byType(TempHistoryCard));
      final loads = tester.getRect(find.byType(LoadHistoryCard));
      expect(temps.left, closeTo(loads.left, 0.5));
      expect(loads.top, greaterThan(temps.bottom));
      expect(temps.top, closeTo(cpu.top, 0.5));
      expect(loads.bottom, closeTo(cpu.bottom, 0.5));
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('display mode: Layout edits cards in place', (tester) async {
      tester.view.physicalSize = const Size(915, 412);
      tester.view.devicePixelRatio = 1;
      final resized = <(CardId, CardSize)>[];
      final hidden = <CardId>[];
      var exited = false;
      await tester.pumpWidget(MaterialApp(
        theme: PulseTheme.build(ThemeId.neon).toThemeData(),
        home: DisplayView(
          entries: buildDashboardEntries(demoData(), ids: const [CardId.cpu, CardId.memory], sizes: const {}),
          settings: const DisplaySettings(pixelShift: false),
          title: 'PC',
          status: 'Live',
          live: true,
          onExit: () => exited = true,
          onEdit: () {},
          onMove: (_, _) {},
          onResize: (c, z) => resized.add((c, z)),
          onHide: hidden.add,
          onResetLayout: () {},
        ),
      ));
      await tester.tapAt(const Offset(450, 300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Layout'));
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget);
      await tester.tap(find.byTooltip('Card size').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wide').last);
      await tester.pumpAndSettle();
      expect(resized, [(CardId.cpu, CardSize.wide)]);
      await tester.tap(find.byTooltip('Hide card').last);
      expect(hidden, [CardId.memory]);
      // Back leaves editing first, then display mode.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Done'), findsNothing);
      expect(exited, isFalse);
      await tester.binding.handlePopRoute();
      expect(exited, isTrue);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Glance layout: rings, temperatures, chart, clock; landscape and portrait', (tester) async {
      for (final size in [const Size(915, 412), const Size(412, 915), const Size(1280, 800)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(MaterialApp(
          theme: PulseTheme.build(ThemeId.neon).toThemeData(),
          home: Scaffold(body: GlanceView(data: demoData(), now: DateTime(2026, 12, 10, 14, 32))),
        ));
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull, reason: '$size');
        expect(find.text('CPU'), findsOneWidget);
        expect(find.text('GPU'), findsOneWidget);
        expect(find.text('14:32'), findsOneWidget);
        expect(find.text('Thu 10 Dec'), findsOneWidget);
        expect(find.text('61'), findsOneWidget); // CPU 61.2 °C
        expect(find.text('67'), findsOneWidget); // GPU 67 °C
        expect(find.textContaining('dashed 75°C'), findsOneWidget);
        expect(find.text('Add a GIF in Media'), findsOneWidget);
        expect(find.byType(GlowRingPainter), findsNothing); // (a painter, not a widget)
        expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is GlowRingPainter), findsNWidgets(2));
      }
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('GPU picker lists the GPUs and reports what to hide', (tester) async {
      Set<String>? hidden;
      await tester.pumpWidget(host(GpuChoiceLink(
        choices: const ['RTX 3070', 'Intel UHD'],
        hidden: const {},
        onChanged: (h) => hidden = h,
      )));
      expect(find.text('Showing 2 of 2 GPUs · Choose'), findsOneWidget);
      await tester.tap(find.byType(TextButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Intel UHD'));
      await tester.pump();
      expect(hidden, {'Intel UHD'});
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('GPUs to show'), findsNothing);
    });

    testWidgets('Glance shows the first GPU that is not hidden', (tester) async {
      final two = fullSnapshotJson();
      two['gpus'] = [...(two['gpus'] as List), {'name': 'Intel UHD', 'load_pct': 5.0, 'temp_c': 44.0}];
      await tester.pumpWidget(MaterialApp(
        theme: PulseTheme.build(ThemeId.neon).toThemeData(),
        home: Scaffold(
          body: GlanceView(
            data: demoData(snapshot: Snapshot.fromJson(two)),
            hiddenGpus: const {'NVIDIA GeForce RTX 3070'},
            now: DateTime(2026, 1, 5, 9, 5),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(find.text('44'), findsOneWidget); // Intel UHD, not the RTX's 67 °C
      expect(find.text('67'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Glance without a GPU shows memory in the second ring', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: PulseTheme.build(ThemeId.retro).toThemeData(),
        home: Scaffold(body: GlanceView(data: demoData(snapshot: sparseSnapshot()), now: DateTime(2026, 1, 5, 9, 5))),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(find.text('RAM'), findsOneWidget);
      expect(find.text('GPU'), findsNothing);
      expect(find.text(kDash), findsOneWidget); // CPU temperature unavailable
      expect(find.text('Mon 5 Jan'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    test('Glance chart: temperatures when there are any, else load', () {
      final t = PulseTheme.build(ThemeId.neon);
      final withTemps = GlanceChartSpec.of(demoData(), t);
      expect(withTemps.temps, isTrue);
      expect(withTemps.caption, contains('Temperature'));
      expect(withTemps.series.length, 2);

      // A laptop like the one this was found on: loads, but no temperature sensors at all.
      final h = History();
      for (var i = 0; i < 60; i++) {
        h
          ..add(Series.cpuTemp, null)
          ..add(Series.cpuLoad, 20.0 + i % 10)
          ..add(Series.gpuTemp(0), null)
          ..add(Series.gpuLoad(0), 3.0);
      }
      final noTemps = sparseSnapshotJson()..['gpus'] = [{'name': 'Intel Iris Xe', 'load_pct': 3.0}];
      final spec = GlanceChartSpec.of(
        DashData(snapshot: Snapshot.fromJson(noTemps), history: h, settings: const AppSettings()),
        t,
      );
      expect(spec.temps, isFalse);
      expect(spec.caption, startsWith('Load, last 60 s'));
      expect(spec.caption, contains('dashed 80%'));
      expect(spec.series.length, 2);
      expect(spec.series.first.$1.whereType<double>().length, 60);
      expect((spec.lo, spec.hi), (0, 100));
    });

    testWidgets('Glance shows a hot CPU with icon and colour', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: PulseTheme.build(ThemeId.neon).toThemeData(),
        home: Scaffold(body: GlanceView(data: demoData(snapshot: fullSnapshot(cpuTemp: 93)), now: DateTime(2026))),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byIcon(Icons.warning_rounded), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('display mode shows a status pill when not live', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: PulseTheme.build(ThemeId.minimal).toThemeData(),
        home: DisplayView(
          entries: buildDashboardEntries(demoData(stale: true), ids: const [CardId.cpu]),
          settings: const DisplaySettings(dim: 0.4),
          title: 'GAMING-PC',
          status: 'Reconnecting…',
          live: false,
          onExit: () {},
          onEdit: () {},
        ),
      ));
      expect(find.text('Reconnecting…'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('dashboard enters and leaves display mode', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const pc = PairedPc(name: 'GAMING-PC', host: '10.0.0.2', port: 8765, pin: '123456');
      final container = ProviderContainer(overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        connectionFactoryProvider.overrideWithValue(
          (pc, interval, onState, onSnapshot) => FakeConnection(pc: pc, onState: onState, onSnapshot: onSnapshot),
        ),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: PulseTheme.build(ThemeId.neon).toThemeData(), home: const DashboardScreen(pc: pc)),
      ));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byTooltip('Display mode'));
      await tester.pump();
      expect(find.byType(DisplayView), findsOneWidget);
      expect(find.text('STORAGE'), findsNothing); // not in the default display cards
      container.read(displayModeProvider.notifier).exit();
      await tester.pump();
      expect(find.byType(DisplayView), findsNothing);
      expect(find.text('STORAGE'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('ambient view shows the stats strip and exits on tap', (tester) async {
      var exited = false;
      await tester.pumpWidget(MaterialApp(
        theme: PulseTheme.build(ThemeId.retro).toThemeData(),
        home: AmbientView(
          snapshot: fullSnapshot(),
          settings: const AppSettings(media: MediaSettings(mode: MediaMode.ambient, ambientDim: 0.5)),
          stale: false,
          onExit: () => exited = true,
        ),
      ));
      expect(find.text('CPU'), findsOneWidget);
      expect(find.text('GPU'), findsOneWidget);
      expect(find.text('61°C'), findsOneWidget);
      expect(find.text('Add a GIF or image in Media'), findsOneWidget);
      await tester.tap(find.byType(AmbientView));
      expect(exited, isTrue);
    });
  });
}

class FakeConnection extends AgentConnection {
  FakeConnection({required super.pc, required super.onState, required super.onSnapshot});

  @override
  void start() {
    final s = fullSnapshot();
    onState(LinkState(
      status: LinkStatus.connected,
      pc: pc,
      info: const AgentInfo(v: 1, name: 'GAMING-PC', agentVersion: '0.1.0'),
      snapshot: s,
      lastMessageAt: DateTime.now(),
      latencyMs: 12,
    ));
    onSnapshot(s);
  }

  void drop() => onState(LinkState(
        status: LinkStatus.reconnecting,
        pc: pc,
        snapshot: fullSnapshot(),
        lastMessageAt: DateTime.now().subtract(const Duration(seconds: 10)),
        retryAt: DateTime.now().add(const Duration(seconds: 4)),
      ));

  void wrongPin() => onState(LinkState(status: LinkStatus.failed, error: LinkError.wrongPin, pc: pc));

  @override
  void reconnectNow() {}

  @override
  void setInterval(int ms) {}
}
