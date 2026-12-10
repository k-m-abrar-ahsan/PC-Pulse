import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/app_settings.dart';
import '../state/providers.dart';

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
