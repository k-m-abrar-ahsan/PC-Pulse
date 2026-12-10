import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../state/app_settings.dart';
import '../theme/pulse_theme.dart';
import 'ambient_view.dart';
import 'dash_card.dart';
import 'dashboard_grid.dart';
import 'fill_cell.dart';
import 'gauges.dart';

/// Natural width of one card before it is scaled to fill the screen.
const double kDisplayCellWidth = 240;

/// Offsets the content cycles through, a few pixels each way (OLED burn-in).
const List<Offset> kPixelShifts = [
  Offset.zero,
  Offset(3, 0),
  Offset(3, 3),
  Offset(0, 3),
  Offset(-3, 3),
  Offset(-3, 0),
  Offset(-3, -3),
  Offset(0, -3),
  Offset(3, -3),
];

/// Display mode: only the chosen cards, scaled to fill the screen, no chrome. A tap shows
/// Exit and Edit for a few seconds; the back gesture also exits.
class DisplayView extends StatefulWidget {
  const DisplayView({
    super.key,
    required this.entries,
    required this.settings,
    required this.title,
    required this.status,
    required this.live,
    required this.onExit,
    required this.onEdit,
    this.shiftEvery = const Duration(minutes: 2),
  });

  final List<GridEntry> entries;
  final DisplaySettings settings;
  final String title;

  /// "Live", "Stale data", "Reconnecting…": shown in the controls, and in a corner when not live.
  final String status;
  final bool live;
  final VoidCallback onExit;
  final VoidCallback onEdit;
  final Duration shiftEvery;

  @override
  State<DisplayView> createState() => _DisplayViewState();
}

class _DisplayViewState extends State<DisplayView> {
  Timer? _shift;
  Timer? _hide;
  int _shiftIndex = 0;
  bool _controls = false;

  @override
  void initState() {
    super.initState();
    _shift = Timer.periodic(widget.shiftEvery, (_) {
      if (mounted && widget.settings.pixelShift) setState(() => _shiftIndex = (_shiftIndex + 1) % kPixelShifts.length);
    });
  }

  @override
  void dispose() {
    _shift?.cancel();
    _hide?.cancel();
    super.dispose();
  }

  void _toggleControls() {
    _hide?.cancel();
    setState(() => _controls = !_controls);
    if (_controls) {
      _hide = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _controls = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final d = widget.settings;
    final shift = d.pixelShift ? kPixelShifts[_shiftIndex] : Offset.zero;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.onExit();
      },
      child: Scaffold(
        backgroundColor: t.background,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggleControls,
          child: Stack(fit: StackFit.expand, children: [
            Transform.translate(
              offset: shift,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: widget.entries.isEmpty
                    ? Center(
                        child: Text('No cards chosen for display mode.\nTap, then Edit.',
                            textAlign: TextAlign.center, style: smallStyle(context, size: 16)),
                      )
                    : LayoutBuilder(builder: (context, c) {
                        final columns = d.columns > 0
                            ? math.min(d.columns, widget.entries.length)
                            : displayColumns(widget.entries.length, c.biggest);
                        // Cards are dead to touch here: a tap anywhere means "show the controls".
                        return IgnorePointer(
                          child: CardFill(child: DisplayGrid(entries: widget.entries, columns: columns)),
                        );
                      }),
              ),
            ),
            if (t.scanlines) const IgnorePointer(child: Scanlines()),
            if (d.dim > 0) IgnorePointer(child: ColoredBox(color: Colors.black.withValues(alpha: d.dim))),
            if (!widget.live && !_controls)
              Positioned(
                right: 12,
                bottom: 12,
                child: IgnorePointer(child: _StatusPill(text: widget.status, color: t.levels.crit)),
              ),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              left: 0,
              right: 0,
              top: _controls ? 0 : -120,
              child: _Controls(
                title: widget.title,
                status: widget.status,
                live: widget.live,
                onExit: widget.onExit,
                onEdit: widget.onEdit,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Equal cells, row by row; a short last row's cards share its full width. Each card is
/// scaled up to fill its cell.
class DisplayGrid extends StatelessWidget {
  const DisplayGrid({super.key, required this.entries, required this.columns, this.gap = 8});

  final List<GridEntry> entries;
  final int columns;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final rows = <List<GridEntry>>[
      for (var i = 0; i < entries.length; i += columns) entries.sublist(i, math.min(i + columns, entries.length)),
    ];
    return Column(children: [
      for (var r = 0; r < rows.length; r++) ...[
        if (r > 0) SizedBox(height: gap),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < rows[r].length; i++) ...[
              if (i > 0) SizedBox(width: gap),
              Expanded(
                child: KeyedSubtree(
                  key: rows[r][i].key,
                  child: FillCell(baseWidth: kDisplayCellWidth, child: rows[r][i].child),
                ),
              ),
            ],
          ]),
        ),
      ],
    ]);
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.6)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(text, style: smallStyle(context, size: 12, color: Colors.white)),
        ]),
      );
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.title,
    required this.status,
    required this.live,
    required this.onExit,
    required this.onEdit,
  });

  final String title;
  final String status;
  final bool live;
  final VoidCallback onExit;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return Container(
      padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + 10, 8, 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black.withValues(alpha: 0.85), Colors.black.withValues(alpha: 0.0)],
        ),
      ),
      child: Row(children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: live ? t.levels.ok : t.levels.crit, shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text('$title  ·  $status',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: smallStyle(context, size: 14, color: Colors.white)),
        ),
        TextButton.icon(onPressed: onEdit, icon: const Icon(Icons.tune_rounded), label: const Text('Edit')),
        const SizedBox(width: 4),
        FilledButton.icon(
          onPressed: onExit,
          icon: const Icon(Icons.fullscreen_exit_rounded),
          label: const Text('Exit'),
        ),
      ]),
    );
  }
}
