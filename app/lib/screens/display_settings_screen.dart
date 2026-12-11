import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_settings.dart';
import '../state/providers.dart';
import '../theme/pulse_theme.dart';
import '../widgets/card_options.dart';
import 'media_screen.dart';
import 'settings_screen.dart';

/// Name shown for each card in display mode (the media card shows here in any media mode).
String displayCardName(CardId c) => c == CardId.media ? 'Media (GIF or image)' : kCardNames[c]!;

/// Chooses what display mode shows, and how.
class DisplaySettingsScreen extends ConsumerWidget {
  const DisplaySettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(settingsProvider.select((s) => s.display));
    final n = ref.read(settingsProvider.notifier);
    final active = ref.watch(displayModeProvider);
    final t = PulseTheme.of(context);
    // Chosen cards first, in their order; the rest after them, unticked.
    final order = [...d.cards, ...CardId.values.where((c) => !d.cards.contains(c))];
    final glance = d.layout == DisplayLayout.glance;
    final gpus = gpuChoices(ref, d.hiddenGpus);
    void setHiddenGpus(Set<String> h) => n.updateDisplay((d) => d.copyWith(hiddenGpus: h));

    void setCards(List<CardId> order, Set<CardId> chosen) =>
        n.updateDisplay((d) => d.copyWith(cards: order.where(chosen.contains).toList()));

    return Scaffold(
      appBar: AppBar(title: const Text('Display mode')),
      body: ReorderableListView(
        padding: const EdgeInsets.only(bottom: 32),
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                'Turns the phone into a dedicated PC display: only the cards you pick, scaled to fill the '
                'screen, with no status bar, buttons or menus, and the screen kept on. Tap the screen to show '
                'Exit, or use the back gesture.',
                style: TextStyle(color: t.textDim),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: FilledButton.icon(
                onPressed: d.cards.isEmpty && !glance
                    ? null
                    : () {
                        ref.read(displayModeProvider.notifier).enter();
                        Navigator.of(context).popUntil((r) => r.isFirst);
                      },
                icon: const Icon(Icons.fullscreen_rounded),
                label: Text(active ? 'Back to display mode' : 'Start display mode'),
              ),
            ),
            const _Header('Layout'),
            ListTile(
              title: const Text('Design'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<DisplayLayout>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: DisplayLayout.cards,
                          label: Text('Cards'),
                          icon: Icon(Icons.grid_view_rounded),
                        ),
                        ButtonSegment(
                          value: DisplayLayout.glance,
                          label: Text('Glance'),
                          icon: Icon(Icons.speed_rounded),
                        ),
                      ],
                      selected: {d.layout},
                      onSelectionChanged: (v) => n.updateDisplay((d) => d.copyWith(layout: v.first)),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      glance
                          ? 'CPU and GPU load rings with their temperatures, a 60 s temperature chart, the clock '
                                'and your GIF (add it in Media). Best in landscape.'
                          : 'The cards you pick below, in a grid.',
                      style: TextStyle(color: t.textDim),
                    ),
                  ],
                ),
              ),
            ),
            if (glance)
              ListTile(
                leading: const Icon(Icons.image_outlined),
                title: const Text('GIF'),
                subtitle: Text(
                  ref.watch(settingsProvider.select((s) => s.media.items.length)) == 0
                      ? 'None yet: add one in Media'
                      : 'From Media',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const MediaScreen())),
              ),
            if (glance && gpus.length > 1)
              ListTile(
                leading: const Icon(Icons.developer_board_rounded),
                title: const Text('GPU'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Glance shows the first GPU you tick.'),
                    GpuChoiceLink(choices: gpus, hidden: d.hiddenGpus, onChanged: setHiddenGpus),
                  ],
                ),
              ),
            if (!glance)
              ListTile(
                title: const Text('Columns'),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Auto')),
                      ButtonSegment(value: 1, label: Text('1')),
                      ButtonSegment(value: 2, label: Text('2')),
                      ButtonSegment(value: 3, label: Text('3')),
                      ButtonSegment(value: 4, label: Text('4')),
                    ],
                    selected: {d.columns},
                    onSelectionChanged: (v) => n.updateDisplay((d) => d.copyWith(columns: v.first)),
                  ),
                ),
              ),
            ListTile(
              title: const Text('Orientation'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<OrientationLock>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: OrientationLock.auto, label: Text('Auto')),
                    ButtonSegment(value: OrientationLock.portrait, label: Text('Portrait')),
                    ButtonSegment(value: OrientationLock.landscape, label: Text('Landscape')),
                  ],
                  selected: {d.orientation},
                  onSelectionChanged: (v) => n.updateDisplay((d) => d.copyWith(orientation: v.first)),
                ),
              ),
            ),
            SwitchListTile(
              title: const Text('Start in display mode'),
              subtitle: const Text('Open straight into it when the app starts'),
              value: d.startOnLaunch,
              onChanged: (v) => n.updateDisplay((d) => d.copyWith(startOnLaunch: v)),
            ),
            SwitchListTile(
              title: const Text('Burn-in protection'),
              subtitle: const Text('Shift everything a few pixels every 2 minutes'),
              value: d.pixelShift,
              onChanged: (v) => n.updateDisplay((d) => d.copyWith(pixelShift: v)),
            ),
            ListTile(
              title: const Text('Dim'),
              subtitle: Slider(
                value: d.dim,
                max: 0.7,
                divisions: 7,
                label: d.dim == 0 ? 'Off' : '${(d.dim * 100).round()}%',
                onChanged: (v) => n.updateDisplay((d) => d.copyWith(dim: v)),
              ),
            ),
            if (!glance) ...[
              const _Header('Cards'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Tick what to show; drag to reorder; pick a size. Fewer cards means bigger numbers. In display '
                  'mode, tap the screen and choose Layout to move and resize the cards right there.',
                  style: TextStyle(color: t.textDim),
                ),
              ),
            ],
          ],
        ),
        onReorderItem: (oldIndex, newIndex) {
          HapticFeedback.selectionClick();
          final o = [...order];
          final item = o.removeAt(oldIndex);
          o.insert(newIndex, item);
          setCards(o, d.cards.toSet());
        },
        children: [
          if (!glance)
            for (final c in order)
              CheckboxListTile(
                key: ValueKey(c),
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(displayCardName(c)),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (d.cards.contains(c))
                      SizeChoice(
                        value: d.sizeOf(c),
                        onChanged: (z) => n.updateDisplay(
                          (d) => d.copyWith(
                            sizes: z == CardSize.small ? ({...d.sizes}..remove(c)) : {...d.sizes, c: z},
                          ),
                        ),
                      ),
                    ?cardOptions(
                      c,
                      focus: d.focus,
                      onFocus: (f) => n.updateDisplay((d) => d.copyWith(focus: f)),
                      gpus: gpus,
                      hiddenGpus: d.hiddenGpus,
                      onHiddenGpus: setHiddenGpus,
                    ),
                  ],
                ),
                secondary: const Icon(Icons.drag_handle),
                value: d.cards.contains(c),
                onChanged: (v) => setCards(order, v == true ? {...d.cards, c} : ({...d.cards}..remove(c))),
              ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        color: PulseTheme.of(context).accent,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.4,
        fontSize: 12,
      ),
    ),
  );
}
