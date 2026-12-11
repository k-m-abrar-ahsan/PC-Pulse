// Renders dashboard screenshots with real fonts, for the README and for eyeballing the UI
// without a device:
//
//   PCPULSE_SCREENSHOTS=../docs/screenshots flutter test test/screenshot_test.dart
//
// Skipped in a normal `flutter test` run.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pcpulse/models/agent_endpoint.dart';
import 'package:pcpulse/models/snapshot.dart';
import 'package:pcpulse/screens/dashboard_screen.dart';
import 'package:pcpulse/screens/settings_screen.dart';
import 'package:pcpulse/services/agent_connection.dart';
import 'package:pcpulse/state/app_settings.dart';
import 'package:pcpulse/state/providers.dart';
import 'package:pcpulse/theme/pulse_theme.dart';
import 'package:pcpulse/widgets/ambient_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

final String? outDir = Platform.environment['PCPULSE_SCREENSHOTS'];

Future<void> loadFonts() async {
  final sdk = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.parent.path;
  final fonts = '$sdk/bin/cache/artifacts/material_fonts';
  Future<ByteData> read(String f) async => ByteData.sublistView(await File('$fonts/$f').readAsBytes());
  await (FontLoader('Roboto')
        ..addFont(read('roboto-regular.ttf'))
        ..addFont(read('roboto-medium.ttf'))
        ..addFont(read('roboto-bold.ttf'))
        ..addFont(read('roboto-black.ttf')))
      .load();
  await (FontLoader('MaterialIcons')..addFont(read('materialicons-regular.otf'))).load();
  // No monospace font ships with the SDK; Roboto Condensed stands in for Retro's.
  await (FontLoader('monospace')
        ..addFont(read('robotocondensed-regular.ttf'))
        ..addFont(read('robotocondensed-bold.ttf')))
      .load();
}

/// Leave out every temperature (a laptop without PawnIO and with an Intel iGPU).
bool noTemps = false;

/// Smoothly varying snapshots, like the agent's demo mode.
List<Snapshot> demoSeries(int n) => [
      for (var i = 0; i < n; i++)
        () {
          final j = fullSnapshotJson(cpuTemp: 58 + 10 * math.sin(i / 9) + 4 * math.sin(i / 3.1), cpuLoad: 35 + 25 * math.sin(i / 7));
          final gpu = (j['gpus'] as List).first as Map<String, dynamic>;
          gpu['temp_c'] = 66 + 6 * math.sin(i / 11 + 1);
          gpu['load_pct'] = 45 + 40 * math.sin(i / 6);
          if (noTemps) {
            // The fixture's maps are typed without nulls: rebuild them.
            j['cpu'] = <String, dynamic>{...(j['cpu'] as Map), 'temp_c': null};
            j['gpus'] = [
              <String, dynamic>{...gpu, 'temp_c': null, 'name': 'Intel(R) Iris(R) Xe Graphics'},
            ];
          }
          final net = j['network'] as Map<String, dynamic>;
          net['down_bps'] = 2.4e6 * (1 + math.sin(i / 4)).abs() + 2e5;
          net['up_bps'] = 3e5 * (1 + math.cos(i / 5)).abs();
          final disks = j['disks'] as List;
          (disks[0] as Map<String, dynamic>)['read_bps'] = 4e7 * math.pow(math.sin(i / 6).abs(), 4);
          (disks[0] as Map<String, dynamic>)['write_bps'] = 1.5e7 * math.pow(math.cos(i / 8).abs(), 6);
          return Snapshot.fromJson(j);
        }(),
    ];

class ShotConnection extends AgentConnection {
  ShotConnection({required super.pc, required super.onState, required super.onSnapshot});

  @override
  void start() {
    final series = demoSeries(90);
    for (final s in series) {
      onSnapshot(s);
    }
    onState(LinkState(
      status: LinkStatus.connected,
      pc: pc,
      info: const AgentInfo(v: 1, name: 'GAMING-PC', agentVersion: '0.1.0'),
      snapshot: series.last,
      lastMessageAt: DateTime.now().add(const Duration(hours: 1)),
      latencyMs: 4,
    ));
  }

  @override
  void reconnectNow() {}

  @override
  void setInterval(int ms) {}
}

Future<void> shoot(
  WidgetTester tester,
  String name,
  Widget app,
  Size logical, {
  double dpr = 2.0,
  Future<void> Function()? before,
}) async {
  tester.view.physicalSize = logical * dpr;
  tester.view.devicePixelRatio = dpr;
  final key = GlobalKey();
  await tester.pumpWidget(RepaintBoundary(key: key, child: app));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  if (before != null) {
    await before();
    await tester.pump(const Duration(milliseconds: 600));
  }
  await tester.runAsync(() async {
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: dpr);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final f = File('$outDir/$name.png')..createSync(recursive: true);
    await f.writeAsBytes(bytes!.buffer.asUint8List());
  });
  await tester.pumpWidget(const SizedBox());
}

void main() {
  testWidgets('dashboard screenshots', (tester) async {
    await tester.runAsync(loadFonts);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const pc = PairedPc(name: 'GAMING-PC', host: '192.168.1.20', port: 8765, pin: '123456');

    Widget app(AppSettings settings, {Widget? home}) {
      prefs.setString('settings.v1', '');
      return ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(() => _FixedSettings(settings)),
          connectionFactoryProvider.overrideWithValue(
            (pc, interval, onState, onSnapshot) => ShotConnection(pc: pc, onState: onState, onSnapshot: onSnapshot),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PulseTheme.build(settings.theme).toThemeData().copyWith(),
          home: home ?? const DashboardScreen(pc: pc),
        ),
      );
    }

    final hot = const AppSettings().copyWith(
      thresholds: const AppSettings().thresholds,
    );
    await shoot(tester, 'dashboard-neon-phone', app(hot), const Size(412, 1600));
    await shoot(tester, 'dashboard-neon-tablet', app(hot), const Size(1280, 800), dpr: 1.5);
    await shoot(tester, 'dashboard-minimal-phone', app(const AppSettings(theme: ThemeId.minimal)), const Size(412, 915));
    // Cards moved and resized: a tall CPU with two small cards beside it, the history charts
    // side by side.
    const custom = AppSettings(
      cardOrder: [
        CardId.cpu, CardId.memory, CardId.fans, CardId.tempHistory, CardId.loadHistory, CardId.gpu,
        CardId.network, CardId.diskActivity, CardId.storage, CardId.media,
      ],
      cardSizes: {
        CardId.cpu: CardSize.tall,
        CardId.tempHistory: CardSize.small,
        CardId.loadHistory: CardSize.small,
        CardId.network: CardSize.small,
        CardId.diskActivity: CardSize.small,
      },
    );
    await shoot(tester, 'dashboard-custom-phone', app(custom), const Size(412, 1500));
    await shoot(
      tester,
      'dashboard-edit-phone',
      app(custom),
      const Size(412, 915),
      before: () => tester.longPress(find.text('MEMORY')),
    );
    await shoot(tester, 'dashboard-retro-landscape', app(const AppSettings(theme: ThemeId.retro)), const Size(915, 412));
    // Display mode, entered through the provider.
    Widget display(DisplaySettings d, {ThemeId theme = ThemeId.neon}) {
      prefs.setString('settings.v1', '');
      return ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          settingsProvider.overrideWith(() => _FixedSettings(AppSettings(theme: theme, display: d))),
          displayModeProvider.overrideWith(_DisplayOn.new),
          connectionFactoryProvider.overrideWithValue(
            (pc, interval, onState, onSnapshot) => ShotConnection(pc: pc, onState: onState, onSnapshot: onSnapshot),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: PulseTheme.build(theme).toThemeData(),
          home: const DashboardScreen(pc: pc),
        ),
      );
    }

    await shoot(tester, 'display-landscape-4', display(const DisplaySettings()), const Size(915, 412));
    await shoot(tester, 'display-portrait-4', display(const DisplaySettings()), const Size(412, 915));
    await shoot(
      tester,
      'display-landscape-2',
      display(const DisplaySettings(cards: [CardId.cpu, CardId.gpu]), theme: ThemeId.retro),
      const Size(915, 412),
    );
    // Main number per card: CPU temperature, GPU load.
    await shoot(
      tester,
      'display-focus-load',
      display(const DisplaySettings(cards: [CardId.cpu, CardId.gpu], focus: {CardId.gpu: CardFocus.load})),
      const Size(915, 412),
    );
    // Sized cards: a tall CPU with memory and GPU stacked beside it.
    const sized = DisplaySettings(
      cards: [CardId.cpu, CardId.memory, CardId.gpu],
      sizes: {CardId.cpu: CardSize.tall},
      pixelShift: false,
    );
    await shoot(tester, 'display-sized-landscape', display(sized), const Size(915, 412));
    // Short cards: both history charts in one column.
    await shoot(
      tester,
      'display-short-landscape',
      display(const DisplaySettings(
        cards: [CardId.cpu, CardId.gpu, CardId.tempHistory, CardId.loadHistory],
        sizes: {CardId.tempHistory: CardSize.short, CardId.loadHistory: CardSize.short},
        pixelShift: false,
      )),
      const Size(915, 412),
    );
    await shoot(
      tester,
      'display-sized-portrait',
      display(const DisplaySettings(
        cards: [CardId.cpu, CardId.gpu, CardId.loadHistory, CardId.memory, CardId.network],
        sizes: {CardId.loadHistory: CardSize.wide},
        pixelShift: false,
      )),
      const Size(412, 915),
    );
    await shoot(
      tester,
      'display-sized-edit',
      display(sized),
      const Size(915, 412),
      before: () async {
        await tester.tapAt(const Offset(450, 300));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.tap(find.text('Layout'));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      },
    );
    await shoot(tester, 'settings-cards', app(const AppSettings(), home: const CardsScreen()), const Size(412, 915));
    await shoot(
      tester,
      'display-portrait-6',
      display(const DisplaySettings(cards: [
        CardId.cpu, CardId.gpu, CardId.memory, CardId.storage, CardId.network, CardId.diskActivity,
      ]), theme: ThemeId.minimal),
      const Size(412, 915),
    );
    const glance = DisplaySettings(layout: DisplayLayout.glance, pixelShift: false);
    await shoot(tester, 'glance-landscape', display(glance), const Size(844, 395));
    await shoot(tester, 'glance-portrait', display(glance), const Size(412, 915));
    // A PC without temperature sensors: the chart shows load instead.
    noTemps = true;
    await shoot(tester, 'glance-no-temps', display(glance), const Size(844, 395));
    noTemps = false;
    await shoot(tester, 'glance-tablet', display(glance, theme: ThemeId.minimal), const Size(1280, 800), dpr: 1.5);
    await shoot(
      tester,
      'ambient',
      app(
        const AppSettings(),
        home: AmbientView(snapshot: demoSeries(1).first, settings: const AppSettings(), stale: false, onExit: () {}),
      ),
      const Size(915, 412),
    );
    addTearDown(tester.view.reset);
  }, skip: outDir == null);
}

class _DisplayOn extends DisplayModeNotifier {
  @override
  bool build() => true;
}

class _FixedSettings extends SettingsNotifier {
  _FixedSettings(this.initial);

  final AppSettings initial;

  @override
  AppSettings build() => initial;
}
