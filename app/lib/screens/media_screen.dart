import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/media_store.dart';
import '../state/app_settings.dart';
import '../state/providers.dart';
import '../widgets/ambient_view.dart';
import '../widgets/media_view.dart';

final mediaStoreProvider = Provider<MediaStore>((ref) => MediaStore());

class MediaScreen extends ConsumerWidget {
  const MediaScreen({super.key});

  Future<void> _addFiles(BuildContext context, WidgetRef ref) async {
    try {
      final items = await ref.read(mediaStoreProvider).pickAndImport();
      if (items.isEmpty) return;
      ref.read(settingsProvider.notifier).updateMedia((m) => m.copyWith(
            items: [...m.items, ...items],
            mode: m.mode == MediaMode.off ? MediaMode.card : m.mode,
          ));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not add the file: $e')));
      }
    }
  }

  Future<void> _addUrl(BuildContext context, WidgetRef ref) async {
    final c = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add from URL'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(hintText: 'https://example.com/loop.gif'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text), child: const Text('Add')),
        ],
      ),
    );
    c.dispose();
    if (url == null) return;
    final item = MediaStore.fromUrl(url);
    if (item == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter an http(s) address')));
      }
      return;
    }
    ref.read(settingsProvider.notifier).updateMedia((m) => m.copyWith(
          items: [...m.items, item],
          mode: m.mode == MediaMode.off ? MediaMode.card : m.mode,
        ));
  }

  void _remove(WidgetRef ref, MediaItem item) {
    ref.read(mediaStoreProvider).delete(item);
    ref.read(settingsProvider.notifier).updateMedia((m) => m.copyWith(items: m.items.where((i) => i.id != item.id).toList()));
  }

  void _setFit(WidgetRef ref, MediaItem item, MediaFit fit) {
    ref.read(settingsProvider.notifier).updateMedia(
          (m) => m.copyWith(items: [for (final i in m.items) i.id == item.id ? i.copyWith(fit: fit) : i]),
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final m = settings.media;
    final notifier = ref.read(settingsProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: const Text('Media')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Display', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        SegmentedButton<MediaMode>(
          segments: const [
            ButtonSegment(value: MediaMode.off, label: Text('Off')),
            ButtonSegment(value: MediaMode.card, label: Text('Card')),
            ButtonSegment(value: MediaMode.background, label: Text('Background')),
            ButtonSegment(value: MediaMode.ambient, label: Text('Ambient')),
          ],
          selected: {m.mode},
          onSelectionChanged: (s) => notifier.updateMedia((m) => m.copyWith(mode: s.first)),
        ),
        const SizedBox(height: 6),
        Text(
          switch (m.mode) {
            MediaMode.off => 'No media on the dashboard.',
            MediaMode.card => 'A media tile in the dashboard grid (move it in Settings > Cards).',
            MediaMode.background => 'Behind the whole dashboard.',
            MediaMode.ambient => 'Media fills the screen with a CPU/GPU strip. Tap to see the dashboard.',
          },
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 20),
        Row(children: [
          Expanded(child: Text('Playlist (${m.items.length})', style: Theme.of(context).textTheme.titleSmall)),
          TextButton.icon(onPressed: () => _addUrl(context, ref), icon: const Icon(Icons.link), label: const Text('URL')),
          FilledButton.icon(
            onPressed: () => _addFiles(context, ref),
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Add'),
          ),
        ]),
        const SizedBox(height: 8),
        if (m.items.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('Add GIF, PNG, JPG or WebP files from this device, or an image URL.'),
          ),
        for (final item in m.items)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox.square(dimension: 64, child: MediaImage(item: item.copyWith(fit: MediaFit.fill), cacheWidth: 160)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      item.isUrl ? item.source : item.source.split(RegExp(r'[\\/]')).last,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<MediaFit>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(visualDensity: VisualDensity.compact),
                      segments: const [
                        ButtonSegment(value: MediaFit.fit, label: Text('Fit')),
                        ButtonSegment(value: MediaFit.fill, label: Text('Fill')),
                        ButtonSegment(value: MediaFit.stretch, label: Text('Stretch')),
                      ],
                      selected: {item.fit},
                      onSelectionChanged: (s) => _setFit(ref, item, s.first),
                    ),
                  ]),
                ),
                IconButton(tooltip: 'Remove', onPressed: () => _remove(ref, item), icon: const Icon(Icons.delete_outline)),
              ]),
            ),
          ),
        if (m.items.length > 1) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Change item every'),
            trailing: DropdownButton<int>(
              value: m.rotateMinutes,
              items: [
                for (final v in {1, 2, 5, 10, 15, 30, 60, m.rotateMinutes}.toList()..sort())
                  DropdownMenuItem(value: v, child: Text('$v min')),
              ],
              onChanged: (v) => notifier.updateMedia((m) => m.copyWith(rotateMinutes: v)),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Shuffle'),
            value: m.shuffle,
            onChanged: (v) => notifier.updateMedia((m) => m.copyWith(shuffle: v)),
          ),
        ],
        const Divider(height: 32),
        Text('Background', style: Theme.of(context).textTheme.titleSmall),
        _SliderRow(
          label: 'Opacity',
          value: m.bgOpacity,
          min: 0.05,
          max: 1,
          display: '${(m.bgOpacity * 100).round()}%',
          onChanged: (v) => notifier.updateMedia((m) => m.copyWith(bgOpacity: v)),
        ),
        _SliderRow(
          label: 'Blur',
          value: m.bgBlur,
          min: 0,
          max: 30,
          display: m.bgBlur.round().toString(),
          onChanged: (v) => notifier.updateMedia((m) => m.copyWith(bgBlur: v)),
        ),
        const Divider(height: 32),
        Text('Ambient', style: Theme.of(context).textTheme.titleSmall),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Start after no touch for'),
          subtitle: Text(m.mode == MediaMode.ambient ? 'Returns to ambient after this long' : 'Off = only by button'),
          trailing: DropdownButton<int>(
            value: m.ambientAfterMinutes,
            items: [
              for (final v in {0, 1, 2, 5, 10, 15, 30, m.ambientAfterMinutes}.toList()..sort())
                DropdownMenuItem(value: v, child: Text(v == 0 ? 'Off' : '$v min')),
            ],
            onChanged: (v) => notifier.updateMedia((m) => m.copyWith(ambientAfterMinutes: v)),
          ),
        ),
        _SliderRow(
          label: 'Dim screen',
          value: m.ambientDim,
          min: 0,
          max: 0.8,
          display: '${(m.ambientDim * 100).round()}%',
          onChanged: (v) => notifier.updateMedia((m) => m.copyWith(ambientDim: v)),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: m.items.isEmpty
              ? null
              : () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      fullscreenDialog: true,
                      builder: (context) => Consumer(
                        builder: (context, ref, _) => AmbientView(
                          snapshot: ref.watch(connectionProvider).snapshot,
                          settings: ref.watch(settingsProvider),
                          stale: ref.watch(isStaleProvider),
                          onExit: () => Navigator.pop(context),
                        ),
                      ),
                    ),
                  ),
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('Preview ambient'),
        ),
      ]),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String display;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(children: [
        SizedBox(width: 96, child: Text(label)),
        Expanded(child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged)),
        SizedBox(width: 48, child: Text(display, textAlign: TextAlign.end)),
      ]);
}
