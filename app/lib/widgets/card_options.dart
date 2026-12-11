import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_settings.dart';
import '../state/providers.dart';
import 'dashboard_grid.dart';

/// Keys of the GPUs worth listing in a picker: the connected PC's GPUs, then any hidden
/// key not among them (a GPU of another PC, or one that's gone), so it can be shown again.
List<String> gpuChoices(WidgetRef ref, Set<String> hidden) {
  final link = ref.watch(connectionProvider);
  final names = link.snapshot?.gpus.map((g) => g.name).toList() ?? link.info?.gpuNames ?? const <String>[];
  final keys = gpuKeys(names);
  return [...keys, ...hidden.where((k) => !keys.contains(k))];
}

/// "Showing 1 of 2 GPUs · Choose", under the GPU card's row in the card lists. Nothing when
/// there's only one GPU to choose from.
class GpuChoiceLink extends StatelessWidget {
  const GpuChoiceLink({super.key, required this.choices, required this.hidden, required this.onChanged});

  final List<String> choices;
  final Set<String> hidden;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final shown = choices.where((k) => !hidden.contains(k)).length;
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
        icon: const Icon(Icons.tune_rounded, size: 16),
        label: Text('Showing $shown of ${choices.length} GPUs · Choose'),
        onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => _GpuPickerDialog(choices: choices, hidden: hidden, onChanged: onChanged),
        ),
      ),
    );
  }
}

class _GpuPickerDialog extends StatefulWidget {
  const _GpuPickerDialog({required this.choices, required this.hidden, required this.onChanged});

  final List<String> choices;
  final Set<String> hidden;
  final ValueChanged<Set<String>> onChanged;

  @override
  State<_GpuPickerDialog> createState() => _GpuPickerDialogState();
}

class _GpuPickerDialogState extends State<_GpuPickerDialog> {
  late final Set<String> _hidden = {...widget.hidden};

  void _toggle(String key, bool show) {
    setState(() => show ? _hidden.remove(key) : _hidden.add(key));
    widget.onChanged({..._hidden});
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('GPUs to show'),
    contentPadding: const EdgeInsets.fromLTRB(8, 16, 8, 0),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final k in widget.choices)
            CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(k),
              value: !_hidden.contains(k),
              onChanged: (v) => _toggle(k, v == true),
            ),
        ],
      ),
    ),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
  );
}

/// "Main number: Temperature | Load", for the cards in [kFocusCards].
class FocusChoice extends StatelessWidget {
  const FocusChoice({super.key, required this.value, required this.onChanged});

  final CardFocus value;
  final ValueChanged<CardFocus> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6, bottom: 2),
    child: Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text('Main number'),
        SegmentedButton<CardFocus>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
          segments: const [
            ButtonSegment(value: CardFocus.temp, label: Text('Temperature')),
            ButtonSegment(value: CardFocus.load, label: Text('Load')),
          ],
          selected: {value},
          onSelectionChanged: (v) => onChanged(v.first),
        ),
      ],
    ),
  );
}

/// The options under a card's row in a card list: the main number (CPU, GPU) and, for the
/// GPU card on a PC with several GPUs, which ones to show. Null when the card has none.
Widget? cardOptions(
  CardId card, {
  required Map<CardId, CardFocus> focus,
  required ValueChanged<Map<CardId, CardFocus>> onFocus,
  required List<String> gpus,
  required Set<String> hiddenGpus,
  required ValueChanged<Set<String>> onHiddenGpus,
}) {
  final options = [
    if (kFocusCards.contains(card))
      FocusChoice(
        value: focus[card] ?? CardFocus.temp,
        onChanged: (f) => onFocus({...focus, card: f}),
      ),
    if (card == CardId.gpu && gpus.length > 1)
      GpuChoiceLink(choices: gpus, hidden: hiddenGpus, onChanged: onHiddenGpus),
  ];
  if (options.isEmpty) return null;
  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: options);
}

/// "Size: Small | Wide | Tall" under a card's row.
class SizeChoice extends StatelessWidget {
  const SizeChoice({super.key, required this.value, required this.onChanged});

  final CardSize value;
  final ValueChanged<CardSize> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: SegmentedButton<CardSize>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
          segments: [
            for (final z in CardSize.values)
              ButtonSegment(value: z, label: Text(kCardSizeNames[z]!)),
          ],
          selected: {value},
          onSelectionChanged: (v) => onChanged(v.first),
        ),
      );
}
