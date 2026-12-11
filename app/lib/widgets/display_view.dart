import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../state/app_settings.dart';
import '../theme/pulse_theme.dart';
import 'ambient_view.dart';
import 'dash_card.dart';
import 'dashboard_grid.dart';
import 'display_grid.dart';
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
    this.content,
    required this.settings,
    required this.title,
    required this.status,
    required this.live,
    required this.onExit,
    required this.onEdit,
    this.onMove,
    this.onResize,
    this.onHide,
    this.onResetLayout,
    this.shiftEvery = const Duration(minutes: 2),
  });

  final List<GridEntry> entries;

  /// A whole-screen layout to show instead of the card grid (the Glance layout).
  final Widget? content;
  final DisplaySettings settings;
  final String title;

  /// "Live", "Stale data", "Reconnecting…": shown in the controls, and in a corner when not live.
  final String status;
  final bool live;
  final VoidCallback onExit;
  final VoidCallback onEdit;

  /// Layout editing in place (Cards layout); without [onMove] there's no Layout button.
  final void Function(CardId card, CardId target)? onMove;
  final void Function(CardId card, CardSize size)? onResize;
  final void Function(CardId card)? onHide;
  final VoidCallback? onResetLayout;
  final Duration shiftEvery;

  @override
  State<DisplayView> createState() => _DisplayViewState();
}

class _DisplayViewState extends State<DisplayView> {
  Timer? _shift;
  Timer? _hide;
  int _shiftIndex = 0;
  bool _controls = false;

  /// Moving and resizing the cards on the screen itself.
  bool _editing = false;

  bool get _canEdit => widget.content == null && widget.onMove != null;

  void _startEditing() {
    _hide?.cancel();
    setState(() {
      _controls = false;
      _editing = true;
    });
  }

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
        if (didPop) return;
        if (_editing) {
          setState(() => _editing = false);
        } else {
          widget.onExit();
        }
      },
      child: Scaffold(
        // Glance is designed on true black (OLED pixels off).
        backgroundColor: widget.content != null ? Colors.black : t.background,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _editing ? null : _toggleControls,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Transform.translate(
                offset: shift,
                child: Padding(
                  // While editing, the grid sits below the edit bar.
                  padding: _editing
                      ? EdgeInsets.fromLTRB(8, MediaQuery.paddingOf(context).top + _kEditBarHeight + 8, 8, 8)
                      : const EdgeInsets.all(8),
                  child: widget.content != null
                      ? IgnorePointer(child: widget.content)
                      : widget.entries.isEmpty
                      ? Center(
                          child: Text(
                            'No cards chosen for display mode.\nTap, then Edit.',
                            textAlign: TextAlign.center,
                            style: smallStyle(context, size: 16),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, c) {
                            final spans = [for (final e in widget.entries) cellSpanOf(e.size)];
                            final sized = spans.any((s) => s != kOneCell);
                            final columns = d.columns > 0
                                ? (sized ? d.columns : math.min(d.columns, widget.entries.length))
                                : displayColumnsFor(spans, c.biggest);
                            final editing = GridEditing(
                              active: true,
                              onStart: () {},
                              onMove: widget.onMove ?? (_, _) {},
                              onResize: widget.onResize ?? (_, _) {},
                              onHide: widget.onHide ?? (_) {},
                            );
                            final grid = CardFill(
                              child: DisplayGrid(
                                columns: columns,
                                baseWidth: kDisplayCellWidth,
                                spans: spans,
                                children: [
                                  for (final e in widget.entries)
                                    KeyedSubtree(
                                      key: e.key,
                                      child: _editing && e.card != null
                                          ? EditableCard(entry: e, card: e.card!, editing: editing)
                                          : e.child,
                                    ),
                                ],
                              ),
                            );
                            // Outside editing, cards are dead to touch: a tap anywhere shows the controls.
                            return _editing ? grid : IgnorePointer(child: grid);
                          },
                        ),
                ),
              ),
              if (t.scanlines) const IgnorePointer(child: Scanlines()),
              if (d.dim > 0)
                IgnorePointer(
                  child: ColoredBox(color: Colors.black.withValues(alpha: d.dim)),
                ),
              if (!widget.live && !_controls)
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: IgnorePointer(
                    child: _StatusPill(text: widget.status, color: t.levels.crit),
                  ),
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
                  onLayout: _canEdit ? _startEditing : null,
                ),
              ),
              if (_editing)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: _EditBar(
                    onReset: widget.onResetLayout,
                    onCards: widget.onEdit,
                    onDone: () => setState(() => _editing = false),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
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
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(text, style: smallStyle(context, size: 12, color: Colors.white)),
      ],
    ),
  );
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.title,
    required this.status,
    required this.live,
    required this.onExit,
    required this.onEdit,
    this.onLayout,
  });

  final String title;
  final String status;
  final bool live;
  final VoidCallback onExit;
  final VoidCallback onEdit;
  final VoidCallback? onLayout;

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
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: live ? t.levels.ok : t.levels.crit, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$title  ·  $status',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: smallStyle(context, size: 14, color: Colors.white),
            ),
          ),
          if (onLayout != null)
            TextButton.icon(
              onPressed: onLayout,
              icon: const Icon(Icons.dashboard_customize_outlined),
              label: const Text('Layout'),
            ),
          TextButton.icon(onPressed: onEdit, icon: const Icon(Icons.tune_rounded), label: const Text('Edit')),
          const SizedBox(width: 4),
          FilledButton.icon(
            onPressed: onExit,
            icon: const Icon(Icons.fullscreen_exit_rounded),
            label: const Text('Exit'),
          ),
        ],
      ),
    );
  }
}

/// Display mode's card size in grid cells (columns, half rows).
CellSpan cellSpanOf(CardSize size) => switch (size) {
  CardSize.short => (1, 1),
  CardSize.small => kOneCell,
  CardSize.wide => (2, 2),
  CardSize.tall => (1, 4),
};

const double _kEditBarHeight = 56;

/// Shown over the top of the screen while the layout is edited.
class _EditBar extends StatelessWidget {
  const _EditBar({required this.onReset, required this.onCards, required this.onDone});

  final VoidCallback? onReset;
  final VoidCallback onCards;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return Container(
      height: MediaQuery.paddingOf(context).top + _kEditBarHeight,
      padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top, 8, 0),
      color: Colors.black.withValues(alpha: 0.85),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Hold a card, drop it on another  ·  size and hide at its top right',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: smallStyle(context, size: 13, color: Colors.white),
            ),
          ),
          TextButton(onPressed: onCards, child: const Text('Cards')),
          if (onReset != null) TextButton(onPressed: onReset, child: const Text('Reset')),
          const SizedBox(width: 4),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: t.accent, foregroundColor: t.background),
            onPressed: onDone,
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }
}
