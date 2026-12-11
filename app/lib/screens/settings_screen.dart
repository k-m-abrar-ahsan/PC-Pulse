import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/agent_endpoint.dart';
import '../state/app_settings.dart';
import '../state/providers.dart';
import '../state/thresholds.dart';
import '../theme/pulse_theme.dart';
import '../util/format.dart';
import '../widgets/card_options.dart';
import 'display_settings_screen.dart';
import 'media_screen.dart';
import 'pin_dialog.dart';

const kCardNames = {
  CardId.cpu: 'CPU',
  CardId.gpu: 'GPU (one card per GPU)',
  CardId.tempHistory: 'Temperature history',
  CardId.loadHistory: 'Load history',
  CardId.memory: 'Memory',
  CardId.storage: 'Storage',
  CardId.network: 'Network',
  CardId.diskActivity: 'Disk activity',
  CardId.fans: 'Fans',
  CardId.media: 'Media (in Card mode)',
};

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final link = ref.watch(connectionProvider);
    final t = PulseTheme.of(context);
    final accent = Color(s.accents[s.theme] ?? PulseTheme.defaultAccent(s.theme).toARGB32());

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        const _Header('Theme'),
        RadioGroup<ThemeId>(
          groupValue: s.theme,
          onChanged: (v) => n.update((s) => s.copyWith(theme: v)),
          child: const Column(children: [
            RadioListTile(value: ThemeId.neon, title: Text('Neon'), subtitle: Text('Dark with cyan and magenta')),
            RadioListTile(value: ThemeId.minimal, title: Text('Minimal Dark')),
            RadioListTile(value: ThemeId.retro, title: Text('Retro Terminal'), subtitle: Text('Green phosphor with scanlines')),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('Accent', style: TextStyle(color: t.textDim)),
            for (final c in PulseTheme.accentChoices)
              Semantics(
                button: true,
                selected: c.toARGB32() == accent.toARGB32(),
                label: 'Accent colour',
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => n.update((s) => s.copyWith(accents: {...s.accents, s.theme: c.toARGB32()})),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: c.toARGB32() == accent.toARGB32() ? t.text : Colors.transparent,
                        width: 3,
                      ),
                    ),
                  ),
                ),
              ),
            TextButton(
              onPressed: () => n.update((s) => s.copyWith(accents: {...s.accents}..remove(s.theme))),
              child: const Text('Reset'),
            ),
          ]),
        ),
        const _Header('Units'),
        ListTile(
          title: const Text('Temperature'),
          trailing: SegmentedButton<TempUnit>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: TempUnit.celsius, label: Text('°C')),
              ButtonSegment(value: TempUnit.fahrenheit, label: Text('°F')),
            ],
            selected: {s.tempUnit},
            onSelectionChanged: (v) => n.update((s) => s.copyWith(tempUnit: v.first)),
          ),
        ),
        ListTile(
          title: const Text('Network speed'),
          trailing: SegmentedButton<RateUnit>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: RateUnit.bytes, label: Text('MB/s')),
              ButtonSegment(value: RateUnit.bits, label: Text('Mb/s')),
            ],
            selected: {s.rateUnit},
            onSelectionChanged: (v) => n.update((s) => s.copyWith(rateUnit: v.first)),
          ),
        ),
        ListTile(
          title: const Text('Refresh interval'),
          subtitle: const Text('Sent to the agent; applies to every connected app'),
          trailing: DropdownButton<int>(
            value: kIntervalChoices.contains(s.intervalMs) ? s.intervalMs : 1000,
            items: [
              for (final v in kIntervalChoices)
                DropdownMenuItem(value: v, child: Text(v < 1000 ? '$v ms' : '${v ~/ 1000} s')),
            ],
            onChanged: (v) => n.update((s) => s.copyWith(intervalMs: v)),
          ),
        ),
        const _Header('Thresholds'),
        _ThresholdTile(
          label: 'CPU temperature',
          value: s.thresholds.cpuTemp,
          min: 40,
          max: 110,
          temp: true,
          unit: s.tempUnit,
          onChanged: (v) => n.update((s) => s.copyWith(thresholds: s.thresholds.copyWith(cpuTemp: v))),
        ),
        _ThresholdTile(
          label: 'GPU temperature',
          value: s.thresholds.gpuTemp,
          min: 40,
          max: 110,
          temp: true,
          unit: s.tempUnit,
          onChanged: (v) => n.update((s) => s.copyWith(thresholds: s.thresholds.copyWith(gpuTemp: v))),
        ),
        _ThresholdTile(
          label: 'CPU / GPU load',
          value: s.thresholds.load,
          min: 30,
          max: 100,
          onChanged: (v) => n.update((s) => s.copyWith(thresholds: s.thresholds.copyWith(load: v))),
        ),
        _ThresholdTile(
          label: 'Drive usage',
          value: s.thresholds.driveUsage,
          min: 30,
          max: 100,
          onChanged: (v) => n.update((s) => s.copyWith(thresholds: s.thresholds.copyWith(driveUsage: v))),
        ),
        _ThresholdTile(
          label: 'SSD temperature',
          value: s.thresholds.ssdTemp,
          min: 30,
          max: 90,
          temp: true,
          unit: s.tempUnit,
          onChanged: (v) => n.update((s) => s.copyWith(thresholds: s.thresholds.copyWith(ssdTemp: v))),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              onPressed: () => n.update((s) => s.copyWith(thresholds: const Thresholds())),
              child: const Text('Reset thresholds'),
            ),
          ),
        ),
        const _Header('Dashboard'),
        ListTile(
          leading: const Icon(Icons.dashboard_customize_outlined),
          title: const Text('Cards'),
          subtitle: const Text('Show, hide, reorder and resize'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const CardsScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.fullscreen_rounded),
          title: const Text('Display mode'),
          subtitle: const Text('Full-screen dashboard with the cards you choose'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const DisplaySettingsScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.image_outlined),
          title: const Text('Media'),
          subtitle: const Text('GIFs and images, background and ambient mode'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const MediaScreen())),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.light_mode_outlined),
          title: const Text('Keep screen on'),
          subtitle: const Text('While the dashboard is visible'),
          value: s.keepScreenOn,
          onChanged: (v) => n.update((s) => s.copyWith(keepScreenOn: v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.fullscreen),
          title: const Text('Immersive full screen'),
          subtitle: const Text('Hide the status and navigation bars (Android)'),
          value: s.immersive,
          onChanged: (v) => n.update((s) => s.copyWith(immersive: v)),
        ),
        ListTile(
          leading: const Icon(Icons.screen_rotation_outlined),
          title: const Text('Orientation'),
          trailing: DropdownButton<OrientationLock>(
            value: s.orientation,
            items: const [
              DropdownMenuItem(value: OrientationLock.auto, child: Text('Auto')),
              DropdownMenuItem(value: OrientationLock.portrait, child: Text('Portrait')),
              DropdownMenuItem(value: OrientationLock.landscape, child: Text('Landscape')),
            ],
            onChanged: (v) => n.update((s) => s.copyWith(orientation: v)),
          ),
        ),
        const _Header('Alerts'),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text('When a critical threshold holds for 10 s. Each alert repeats at most every 5 minutes. '
              'Alerts work only while the app is open.'),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.vibration),
          title: const Text('Vibrate'),
          value: s.alertVibrate,
          onChanged: (v) => n.update((s) => s.copyWith(alertVibrate: v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.notifications_outlined),
          title: const Text('Show a notification'),
          value: s.alertNotify,
          onChanged: (v) async {
            if (v && !await ref.read(alertServiceProvider).requestPermission()) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Allow notifications for PC Pulse in system settings')),
                );
              }
              return;
            }
            n.update((s) => s.copyWith(alertNotify: v));
          },
        ),
        const _Header('Paired PCs'),
        const _PairedList(),
        const _Header('About'),
        ListTile(
          title: const Text('PC Pulse'),
          subtitle: Text([
            'App 1.1.3, data contract v1',
            if (link.info?.agentVersion != null) 'Agent ${link.info!.agentVersion} on ${link.info!.hostname ?? '?'}',
            if (link.info?.os != null) link.info!.os!,
          ].join('\n')),
          isThreeLine: link.info != null,
        ),
      ]),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 6),
        child: Text(
          text.toUpperCase(),
          style: TextStyle(
            color: PulseTheme.of(context).accent,
            fontWeight: FontWeight.w800,
            fontSize: 12,
            letterSpacing: 1.4,
          ),
        ),
      );
}

class _ThresholdTile extends StatelessWidget {
  const _ThresholdTile({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.temp = false,
    this.unit = TempUnit.celsius,
  });

  final String label;
  final Limits value;
  final double min;
  final double max;
  final bool temp;
  final TempUnit unit;
  final ValueChanged<Limits> onChanged;

  String _fmt(double v) => temp ? formatTemp(v, unit) : '${v.round()}%';

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label)),
          Text('Warning ${_fmt(value.warn)}', style: TextStyle(color: t.levels.warn, fontSize: 13)),
          const SizedBox(width: 12),
          Text('Critical ${_fmt(value.crit)}', style: TextStyle(color: t.levels.crit, fontSize: 13)),
        ]),
        RangeSlider(
          values: RangeValues(value.warn.clamp(min, max), value.crit.clamp(min, max)),
          min: min,
          max: max,
          divisions: (max - min).round(),
          labels: RangeLabels(_fmt(value.warn), _fmt(value.crit)),
          onChanged: (r) => onChanged(Limits(r.start.roundToDouble(), r.end.roundToDouble())),
        ),
      ]),
    );
  }
}

class _PairedList extends ConsumerWidget {
  const _PairedList();

  Future<void> _rename(BuildContext context, WidgetRef ref, PairedPc pc) async {
    final c = TextEditingController(text: pc.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename'),
        content: TextField(controller: c, autofocus: true, onSubmitted: (v) => Navigator.pop(context, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text), child: const Text('Save')),
        ],
      ),
    );
    c.dispose();
    if (name != null && name.trim().isNotEmpty) {
      ref.read(pairedPcsProvider.notifier).replace(pc.id, pc.copyWith(name: name.trim()));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paired = ref.watch(pairedPcsProvider);
    if (paired.isEmpty) {
      return const ListTile(title: Text('No paired PCs yet'));
    }
    return Column(children: [
      for (final pc in paired)
        ListTile(
          leading: const Icon(Icons.desktop_windows_outlined),
          title: Text(pc.name),
          subtitle: Text('${pc.host}:${pc.port}${pc.pin.isEmpty ? '' : '  ·  PIN ••••••'}'),
          trailing: PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'rename':
                  await _rename(context, ref, pc);
                case 'pin':
                  final pin = await showPinDialog(context, pcName: pc.name, initial: pc.pin);
                  if (pin != null) ref.read(pairedPcsProvider.notifier).replace(pc.id, pc.copyWith(pin: pin));
                case 'forget':
                  ref.read(pairedPcsProvider.notifier).forget(pc.id);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'rename', child: Text('Rename')),
              PopupMenuItem(value: 'pin', child: Text('Edit PIN')),
              PopupMenuItem(value: 'forget', child: Text('Forget')),
            ],
          ),
        ),
    ]);
  }
}

/// Show/hide and drag to reorder the dashboard cards.
class CardsScreen extends ConsumerWidget {
  const CardsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final gpus = gpuChoices(ref, s.hiddenGpus);
    return Scaffold(
      appBar: AppBar(title: const Text('Cards')),
      body: ReorderableListView(
        padding: const EdgeInsets.only(bottom: 24),
        header: const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Drag to reorder. You can also long-press a card on the dashboard to move or resize it '
              'there. The header bar is always shown; the Fans card hides itself when the PC reports no fans.'),
        ),
        onReorderItem: (oldIndex, newIndex) {
          HapticFeedback.selectionClick();
          n.update((s) {
            final order = [...s.cardOrder];
            final item = order.removeAt(oldIndex);
            order.insert(newIndex, item);
            return s.copyWith(cardOrder: order);
          });
        },
        children: [
          for (final c in s.cardOrder)
            SwitchListTile(
              key: ValueKey(c),
              title: Text(kCardNames[c]!),
              subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizeChoice(
                  value: s.sizeOf(c),
                  onChanged: (z) => n.update((s) => s.copyWith(
                        cardSizes: z == defaultCardSize(c) ? ({...s.cardSizes}..remove(c)) : {...s.cardSizes, c: z},
                      )),
                ),
                ?cardOptions(
                  c,
                  focus: s.focus,
                  onFocus: (f) => n.update((s) => s.copyWith(focus: f)),
                  gpus: gpus,
                  hiddenGpus: s.hiddenGpus,
                  onHiddenGpus: (h) => n.update((s) => s.copyWith(hiddenGpus: h)),
                ),
              ]),
              secondary: const Icon(Icons.drag_handle),
              value: !s.hiddenCards.contains(c),
              onChanged: (v) => n.update((s) => s.copyWith(
                    hiddenCards: v ? ({...s.hiddenCards}..remove(c)) : {...s.hiddenCards, c},
                  )),
            ),
        ],
      ),
    );
  }
}
