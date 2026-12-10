import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../state/app_settings.dart';
import '../theme/pulse_theme.dart';

BoxFit boxFitOf(MediaFit fit) => switch (fit) {
      MediaFit.fit => BoxFit.contain,
      MediaFit.fill => BoxFit.cover,
      MediaFit.stretch => BoxFit.fill,
    };

/// Picks the next playlist index: in order, or shuffled without repeating the current.
int nextMediaIndex(int current, int count, {required bool shuffle, math.Random? random}) {
  if (count <= 1) return 0;
  if (!shuffle) return (current + 1) % count;
  final r = random ?? math.Random();
  var next = r.nextInt(count - 1);
  if (next >= current) next++;
  return next;
}

/// Plays a playlist of GIF/PNG/JPG/WebP items, crossfading every [rotateMinutes].
/// Animated GIF and WebP play natively.
class MediaView extends StatefulWidget {
  const MediaView({
    super.key,
    required this.items,
    this.rotateMinutes = 5,
    this.shuffle = false,
    this.placeholder,
  });

  final List<MediaItem> items;
  final int rotateMinutes;
  final bool shuffle;
  final Widget? placeholder;

  @override
  State<MediaView> createState() => _MediaViewState();
}

class _MediaViewState extends State<MediaView> {
  int _index = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _restartTimer();
  }

  @override
  void didUpdateWidget(MediaView old) {
    super.didUpdateWidget(old);
    if (_index >= widget.items.length) _index = 0;
    if (old.rotateMinutes != widget.rotateMinutes || old.items.length != widget.items.length) _restartTimer();
  }

  void _restartTimer() {
    _timer?.cancel();
    if (widget.items.length < 2) return;
    _timer = Timer.periodic(Duration(minutes: widget.rotateMinutes), (_) {
      if (!mounted) return;
      setState(() => _index = nextMediaIndex(_index, widget.items.length, shuffle: widget.shuffle));
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return widget.placeholder ?? const SizedBox.shrink();
    final item = widget.items[_index.clamp(0, widget.items.length - 1)];
    return LayoutBuilder(builder: (context, c) {
      // Decode at display size: keeps a full-screen GIF's frames small in memory.
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final w = c.maxWidth.isFinite ? (c.maxWidth * dpr).round() : null;
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 900),
        child: SizedBox.expand(
          key: ValueKey(item.id),
          child: MediaImage(item: item, cacheWidth: w),
        ),
      );
    });
  }
}

class MediaImage extends StatelessWidget {
  const MediaImage({super.key, required this.item, this.cacheWidth});

  final MediaItem item;
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    final fit = boxFitOf(item.fit);
    Widget error(BuildContext context, Object e, StackTrace? s) => Center(
          child: Icon(Icons.broken_image_outlined, color: PulseTheme.of(context).textDim, size: 40),
        );
    // Only bound the decode size when the image fills the box; "fit" keeps aspect.
    final cw = fit == BoxFit.contain ? null : cacheWidth;
    return item.isUrl
        ? Image.network(item.source, fit: fit, gaplessPlayback: true, cacheWidth: cw, errorBuilder: error)
        : Image.file(File(item.source), fit: fit, gaplessPlayback: true, cacheWidth: cw, errorBuilder: error);
  }
}
