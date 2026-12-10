import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../models/agent_endpoint.dart';
import '../models/snapshot.dart';
import '../services/agent_connection.dart';
import '../services/system_ui.dart';
import '../state/app_settings.dart';
import '../state/providers.dart';
import '../theme/pulse_theme.dart';
import '../util/format.dart';
import '../widgets/ambient_view.dart';
import '../widgets/cards.dart';
import '../widgets/dash_card.dart';
import '../widgets/dashboard_grid.dart';
import '../widgets/display_view.dart';
import '../widgets/glance_view.dart';
import '../widgets/gauges.dart';
import '../widgets/media_view.dart';
import 'connect_screen.dart';
import 'display_settings_screen.dart';
import 'media_screen.dart';
import 'pin_dialog.dart';
import 'settings_screen.dart';

void showWarningsDialog(BuildContext context, List<String> warnings) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Agent warnings'),
      content: SingleChildScrollView(
        child: Text(warnings.isEmpty
            ? 'The agent reports no problems. A sensor shown as — is not available on this PC.'
            : warnings.join('\n\n')),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
    ),
  );
}

/// Builds the cards [ids] (default: the dashboard's visible cards), in that order. The GPU
/// card expands to one card per GPU not in [hiddenGpus]; [focus] picks the CPU and GPU
/// cards' main number. Both default to the dashboard's settings.
List<GridEntry> buildDashboardEntries(
  DashData data, {
  List<CardId>? ids,
  Set<String>? hiddenGpus,
  Map<CardId, CardFocus>? focus,
  VoidCallback? onToggleRange,
}) {
  final s = data.snapshot;
  final entries = <GridEntry>[];
  // With an explicit map, a card it doesn't mention shows temperature (null: the card
  // falls back to the dashboard's setting).
  CardFocus? focusOf(CardId c) => focus == null ? null : (focus[c] ?? CardFocus.temp);
  for (final id in ids ?? data.settings.visibleCards) {
    switch (id) {
      case CardId.cpu:
        entries.add(GridEntry(key: const ValueKey('cpu'), weight: 5, child: CpuCard(data: data, focus: focusOf(CardId.cpu))));
      case CardId.gpu:
        for (final i in shownGpuIndices(s.gpus.map((g) => g.name), hiddenGpus ?? data.settings.hiddenGpus)) {
          entries.add(GridEntry(key: ValueKey('gpu$i'), weight: 5.5, child: GpuCard(data: data, index: i, focus: focusOf(CardId.gpu))));
        }
      case CardId.tempHistory:
        entries.add(GridEntry(
          key: const ValueKey('temps'),
          weight: 3,
          wide: true,
          child: TempHistoryCard(data: data, onToggleRange: onToggleRange),
        ));
      case CardId.memory:
        entries.add(GridEntry(key: const ValueKey('mem'), weight: 4, child: MemoryCard(data: data)));
      case CardId.storage:
        entries.add(GridEntry(
          key: const ValueKey('storage'),
          weight: 1 + 1.2 * s.drives.length,
          wide: true,
          child: StorageCard(data: data),
        ));
      case CardId.network:
        entries.add(GridEntry(key: const ValueKey('net'), weight: 3, wide: true, child: NetworkCard(data: data)));
      case CardId.diskActivity:
        entries.add(GridEntry(key: const ValueKey('disk'), weight: 3, wide: true, child: DiskActivityCard(data: data)));
      case CardId.fans:
        if (s.fans.isNotEmpty) {
          entries.add(GridEntry(key: const ValueKey('fans'), weight: 1 + 0.6 * s.fans.length, child: FansCard(data: data)));
        }
      case CardId.media:
        final m = data.settings.media;
        entries.add(GridEntry(
          key: const ValueKey('media'),
          weight: 4,
          child: RepaintBoundary(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: AspectRatio(
                aspectRatio: 1,
                child: MediaView(
                  items: m.items,
                  rotateMinutes: m.rotateMinutes,
                  shuffle: m.shuffle,
                  placeholder: const Center(child: Icon(Icons.add_photo_alternate_outlined, size: 40)),
                ),
              ),
            ),
          ),
        ));
    }
  }
  return entries;
}

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key, required this.pc});

  final PairedPc pc;

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> with WidgetsBindingObserver {
  Timer? _idle;
  bool _ambient = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Start (or keep) the connection after the first frame: it updates providers.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctrl = ref.read(connectionProvider.notifier);
      if (ctrl.pc?.id != widget.pc.id || ctrl.pc?.pin != widget.pc.pin) ctrl.connect(widget.pc);
    });
    _ambient = ref.read(settingsProvider).media.mode == MediaMode.ambient;
    _resetIdle();
    _applyScreen();
  }

  bool get _display => ref.read(displayModeProvider);

  /// System bars, orientation and wakelock for the current mode.
  void _applyScreen() {
    final s = ref.read(settingsProvider);
    if (_display) {
      applyDisplaySystemUi(s.display);
      _applyWakelock(true);
    } else {
      applySystemUi(s);
      _applyWakelock(s.keepScreenOn);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idle?.cancel();
    WakelockPlus.disable().catchError((_) {});
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Back from the background or the screen was off: check the link right away.
      ref.read(connectionProvider.notifier).reconnectNow();
      _applyScreen();
    }
  }

  void _applyWakelock(bool on) {
    (on ? WakelockPlus.enable() : WakelockPlus.disable()).catchError((_) {});
  }

  /// Ambient starts after N minutes without a touch (or returns to it, in ambient mode).
  void _resetIdle() {
    _idle?.cancel();
    if (_display) return; // display mode never turns into ambient
    final m = ref.read(settingsProvider).media;
    Duration? after;
    if (m.mode == MediaMode.ambient) {
      after = Duration(minutes: m.ambientAfterMinutes > 0 ? m.ambientAfterMinutes : 1);
    } else if (m.ambientAfterMinutes > 0 && m.items.isNotEmpty && m.mode != MediaMode.off) {
      after = Duration(minutes: m.ambientAfterMinutes);
    }
    if (after != null) {
      _idle = Timer(after, () {
        if (mounted && !_display) setState(() => _ambient = true);
      });
    }
  }

  void _exitAmbient() {
    setState(() => _ambient = false);
    _resetIdle();
  }

  Future<void> _switchPc() async {
    if (_display) ref.read(displayModeProvider.notifier).exit();
    ref.read(connectionProvider.notifier).disconnect();
    ref.read(pairedPcsProvider.notifier).clearLast();
    await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => const ConnectScreen()));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsProvider.select((s) => (s.keepScreenOn, s.display.orientation)), (_, _) => _applyScreen());
    ref.listen(settingsProvider.select((s) => s.media), (_, _) => _resetIdle());
    ref.listen(displayModeProvider, (_, on) {
      if (on) _ambient = false;
      _applyScreen();
      _resetIdle();
    });
    final display = ref.watch(displayModeProvider);
    final link = ref.watch(connectionProvider);
    final settings = ref.watch(settingsProvider);
    final stale = ref.watch(isStaleProvider);
    final t = PulseTheme.of(context);

    if (link.status == LinkStatus.failed) {
      return _FailurePanel(link: link, pc: widget.pc, onSwitch: _switchPc);
    }
    final snap = link.snapshot;
    if (snap == null) {
      return _ConnectingPanel(pc: widget.pc, link: link, onCancel: _switchPc);
    }
    if (_ambient && !display) {
      return AmbientView(snapshot: snap, settings: settings, stale: stale, onExit: _exitAmbient);
    }

    final ctrl = ref.read(connectionProvider.notifier);
    final warnings = snap.warnings.isNotEmpty ? snap.warnings : (link.info?.warnings ?? const <String>[]);
    final data = DashData(
      snapshot: snap,
      history: ctrl.history,
      settings: settings,
      stale: stale,
      intervalMs: settings.intervalMs,
      onShowWarnings: (c) => showWarningsDialog(c, warnings),
    );
    final entries = buildDashboardEntries(
      data,
      onToggleRange: () => ref.read(settingsProvider.notifier).update((s) => s.copyWith(tempHistoryLong: !s.tempHistoryLong)),
    );
    final m = settings.media;

    if (display) {
      final connected = link.status == LinkStatus.connected;
      return DisplayView(
        entries: settings.display.layout == DisplayLayout.cards
            ? buildDashboardEntries(
                data,
                ids: settings.display.cards,
                hiddenGpus: settings.display.hiddenGpus,
                focus: settings.display.focus,
              )
            : const [],
        content: settings.display.layout == DisplayLayout.glance
            ? GlanceView(data: data, hiddenGpus: settings.display.hiddenGpus)
            : null,
        settings: settings.display,
        title: link.info?.name ?? widget.pc.name,
        status: !connected ? 'Reconnecting…' : (stale ? 'Stale data' : 'Live'),
        live: connected && !stale,
        onExit: () => ref.read(displayModeProvider.notifier).exit(),
        onEdit: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const DisplaySettingsScreen())),
      );
    }

    return Scaffold(
      body: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _resetIdle(),
        child: Stack(fit: StackFit.expand, children: [
          if (m.mode == MediaMode.background && m.items.isNotEmpty)
            Opacity(
              opacity: m.bgOpacity,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: m.bgBlur, sigmaY: m.bgBlur, tileMode: TileMode.decal),
                child: MediaView(items: m.items, rotateMinutes: m.rotateMinutes, shuffle: m.shuffle),
              ),
            ),
          SafeArea(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _HeaderBar(
                name: link.info?.name ?? widget.pc.name,
                snapshot: snap,
                link: link,
                stale: stale,
                warnings: warnings,
                onMedia: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const MediaScreen())),
                onSettings: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
                onSwitch: _switchPc,
                onAmbient: m.items.isEmpty ? null : () => setState(() => _ambient = true),
                onDisplay: () => ref.read(displayModeProvider.notifier).enter(),
              ),
              if (link.status != LinkStatus.connected) const _ReconnectBanner(),
              Expanded(child: DashboardGrid(entries: entries)),
            ]),
          ),
          if (t.scanlines) const IgnorePointer(child: Scanlines()),
        ]),
      ),
    );
  }
}

class _HeaderBar extends ConsumerWidget {
  const _HeaderBar({
    required this.name,
    required this.snapshot,
    required this.link,
    required this.stale,
    required this.warnings,
    required this.onMedia,
    required this.onSettings,
    required this.onSwitch,
    required this.onDisplay,
    this.onAmbient,
  });

  final String name;
  final Snapshot snapshot;
  final LinkState link;
  final bool stale;
  final List<String> warnings;
  final VoidCallback onMedia;
  final VoidCallback onSettings;
  final VoidCallback onSwitch;
  final VoidCallback onDisplay;
  final VoidCallback? onAmbient;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = PulseTheme.of(context);
    final connected = link.status == LinkStatus.connected;
    final (dot, status) = !connected
        ? (t.levels.crit, 'Disconnected')
        : stale
            ? (t.levels.warn, 'Stale data')
            : (t.levels.ok, 'Live');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
      child: Row(children: [
        Semantics(
          label: status,
          child: Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: dot,
              shape: BoxShape.circle,
              boxShadow: t.glow ? [BoxShadow(color: dot.withValues(alpha: 0.8), blurRadius: 8)] : null,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: t.text, fontFamily: t.fontFamily)),
            Text(
              [
                status,
                'up ${formatUptime(snapshot.system.uptimeS)}',
                if (link.latencyMs != null) '${link.latencyMs} ms',
                if (link.info?.demo ?? false) 'demo',
              ].join('  ·  '),
              style: smallStyle(context, size: 12),
            ),
          ]),
        ),
        if (warnings.isNotEmpty)
          IconButton(
            tooltip: 'Agent warnings',
            onPressed: () => showWarningsDialog(context, warnings),
            icon: Badge(label: Text('${warnings.length}'), child: Icon(Icons.warning_amber_rounded, color: t.levels.warn)),
          ),
        if (onAmbient != null)
          IconButton(tooltip: 'Ambient mode', onPressed: onAmbient, icon: const Icon(Icons.nightlight_round)),
        IconButton(tooltip: 'Display mode', onPressed: onDisplay, icon: const Icon(Icons.fullscreen_rounded)),
        PopupMenuButton<String>(
          tooltip: 'Menu',
          onSelected: (v) => switch (v) {
            'media' => onMedia(),
            'settings' => onSettings(),
            _ => onSwitch(),
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'media', child: ListTile(leading: Icon(Icons.image_outlined), title: Text('Media'))),
            PopupMenuItem(value: 'settings', child: ListTile(leading: Icon(Icons.settings_outlined), title: Text('Settings'))),
            PopupMenuItem(value: 'switch', child: ListTile(leading: Icon(Icons.swap_horiz_rounded), title: Text('Switch PC'))),
          ],
        ),
      ]),
    );
  }
}

class _ReconnectBanner extends ConsumerWidget {
  const _ReconnectBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = PulseTheme.of(context);
    final retryIn = ref.watch(retryInProvider);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: t.levels.crit.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: t.levels.crit.withValues(alpha: 0.5)),
      ),
      child: Row(children: [
        SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2, color: t.levels.crit)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            retryIn == null || retryIn == 0 ? 'Reconnecting…' : 'Reconnecting in $retryIn s',
            style: smallStyle(context, color: t.text, size: 13),
          ),
        ),
        TextButton(onPressed: () => ref.read(connectionProvider.notifier).reconnectNow(), child: const Text('Retry now')),
      ]),
    );
  }
}

class _ConnectingPanel extends ConsumerWidget {
  const _ConnectingPanel({required this.pc, required this.link, required this.onCancel});

  final PairedPc pc;
  final LinkState link;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final retryIn = ref.watch(retryInProvider);
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 20),
            Text('Connecting to ${pc.name}', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              retryIn != null && retryIn > 0
                  ? 'No answer from ${pc.host}:${pc.port}. Retrying in $retryIn s…'
                  : '${pc.host}:${pc.port}',
              textAlign: TextAlign.center,
              style: smallStyle(context, size: 13),
            ),
            const SizedBox(height: 20),
            OutlinedButton(onPressed: onCancel, child: const Text('Choose another PC')),
          ]),
        ),
      ),
    );
  }
}

class _FailurePanel extends ConsumerWidget {
  const _FailurePanel({required this.link, required this.pc, required this.onSwitch});

  final LinkState link;
  final PairedPc pc;
  final VoidCallback onSwitch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = PulseTheme.of(context);
    final wrongPin = link.error == LinkError.wrongPin;
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(wrongPin ? Icons.lock_outline_rounded : Icons.system_update_alt_rounded, size: 48, color: t.levels.warn),
            const SizedBox(height: 16),
            Text(wrongPin ? 'Wrong PIN' : 'Update the agent', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(
              wrongPin
                  ? '${pc.name} rejected the PIN. It may have been regenerated: check the tray menu on the PC.'
                  : '${pc.name} runs data version ${link.agentVersion ?? '?'}, but this app needs version 1. '
                      'Install the matching PC Pulse agent.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            Wrap(spacing: 12, runSpacing: 8, alignment: WrapAlignment.center, children: [
              if (wrongPin)
                FilledButton(
                  onPressed: () async {
                    final pin = await showPinDialog(context, pcName: pc.name, error: 'The previous PIN was rejected');
                    if (pin == null || !context.mounted) return;
                    final updated = pc.copyWith(pin: pin);
                    ref.read(pairedPcsProvider.notifier).remember(updated);
                    await Navigator.of(context).pushReplacement(
                      MaterialPageRoute<void>(builder: (_) => DashboardScreen(pc: updated)),
                    );
                  },
                  child: const Text('Enter PIN'),
                ),
              OutlinedButton(onPressed: onSwitch, child: const Text('Choose another PC')),
            ]),
          ]),
        ),
      ),
    );
  }
}
