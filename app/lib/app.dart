import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'screens/connect_screen.dart';
import 'screens/dashboard_screen.dart';
import 'services/system_ui.dart';
import 'state/providers.dart';
import 'theme/pulse_theme.dart';

class PulseApp extends ConsumerStatefulWidget {
  const PulseApp({super.key});

  @override
  ConsumerState<PulseApp> createState() => _PulseAppState();
}

class _PulseAppState extends ConsumerState<PulseApp> {
  @override
  void initState() {
    super.initState();
    applySystemUi(ref.read(settingsProvider));
    ref.read(alertServiceProvider).init();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsProvider, (prev, next) {
      if (prev?.orientation != next.orientation || prev?.immersive != next.immersive) applySystemUi(next);
    });
    final theme = ref.watch(settingsProvider.select((s) => s.theme));
    final accent = ref.watch(settingsProvider.select((s) => s.accents[s.theme]));
    final pulse = PulseTheme.build(theme, accent: accent == null ? null : Color(accent));
    // Read once: the home screen is decided at launch only.
    final last = ref.read(pairedPcsProvider.notifier).last;

    return MaterialApp(
      title: 'PC Pulse',
      debugShowCheckedModeBanner: false,
      theme: pulse.toThemeData(),
      // Honour system font scaling, up to 130% so the dashboard layout holds.
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(textScaler: mq.textScaler.clamp(minScaleFactor: 0.8, maxScaleFactor: 1.3)),
          child: child!,
        );
      },
      home: last == null ? const ConnectScreen() : DashboardScreen(pc: last),
    );
  }
}
