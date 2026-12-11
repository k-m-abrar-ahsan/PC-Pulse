import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../state/app_settings.dart';
import '../theme/pulse_theme.dart';
import 'dash_card.dart';
import 'display_grid.dart';

/// Column count for the dashboard width: 2 on a portrait phone, 3-4 wider.
int columnsForWidth(double width) {
  if (width < 640) return 2;
  if (width < 1100) return 3;
  return 4;
}

class GridEntry {
  const GridEntry({required this.key, required this.child, this.card, this.size = CardSize.small, this.label = ''});

  final Key key;
  final Widget child;

  /// The card this entry shows (several GPU entries share [CardId.gpu]); null for
  /// entries that can't be moved or resized.
  final CardId? card;
  final CardSize size;

  /// Name shown while the card is dragged.
  final String label;
}

/// One cell of a band: one card, or two stacked (beside a tall card).
class GridCell {
  GridCell(this.span, this.entries);

  /// Columns it covers: 1, or 2 for a wide card.
  final int span;
  final List<GridEntry> entries;
}

/// Splits [entries] into bands (rows of cells), keeping their order.
///
/// Cells fill a band left to right: a small or tall card takes one column, a wide one two
/// (all of them on a phone). Once a band holds a tall card, the next card of the same width
/// stacks under a lone card in the band's last cell, so the two small cards after a tall
/// one sit stacked beside it. Two short cards in a row always stack. Every card in a band is
/// stretched to the band's height.
List<List<GridCell>> planBands(List<GridEntry> entries, int columns) {
  columns = math.max(1, columns);
  final bands = <List<GridCell>>[];
  List<GridCell>? band;
  var used = 0;
  var tall = false;
  for (final e in entries) {
    final span = e.size == CardSize.wide ? math.min(2, columns) : 1;
    final last = band?.last;
    final first = last?.entries.first.size;
    if (e.size != CardSize.tall &&
        last != null &&
        last.span == span &&
        last.entries.length == 1 &&
        first != CardSize.tall &&
        (tall || (e.size == CardSize.short && first == CardSize.short))) {
      last.entries.add(e);
      continue;
    }
    if (band == null || used + span > columns) {
      band = [];
      bands.add(band);
      used = 0;
      tall = false;
    }
    band.add(GridCell(span, [e]));
    used += span;
    if (e.size == CardSize.tall) tall = true;
  }
  return bands;
}

/// Column count for display mode with [cards] one-cell cards (see [displayColumnsFor]).
int displayColumns(int cards, Size screen) => displayColumnsFor(List.filled(cards, kOneCell), screen);

/// What the dashboard does when its layout is edited.
class GridEditing {
  const GridEditing({
    required this.active,
    required this.onStart,
    required this.onMove,
    required this.onResize,
    required this.onHide,
  });

  final bool active;

  /// A card was long-pressed outside edit mode.
  final VoidCallback onStart;

  /// [card] was dropped on [target]: it takes [target]'s place.
  final void Function(CardId card, CardId target) onMove;
  final void Function(CardId card, CardSize size) onResize;
  final void Function(CardId card) onHide;
}

/// The cards laid out in [columns] columns, without scrolling (it takes its natural height).
class GridBody extends StatelessWidget {
  const GridBody({
    super.key,
    required this.entries,
    required this.columns,
    this.gap = 12,
    this.editing,
    this.onDragUpdate,
    this.onDragEnd,
  });

  final List<GridEntry> entries;
  final int columns;
  final double gap;
  final GridEditing? editing;
  final ValueChanged<Offset>? onDragUpdate;
  final VoidCallback? onDragEnd;

  @override
  Widget build(BuildContext context) {
    final bands = planBands(entries, columns);
    final rows = <Widget>[];
    for (final band in bands) {
      if (rows.isNotEmpty) rows.add(SizedBox(height: gap));
      final slots = <BandSlot>[];
      final children = <Widget>[];
      var col = 0;
      for (var c = 0; c < band.length; c++) {
        final cell = band[c];
        for (final e in cell.entries) {
          slots.add(BandSlot(cell: c, column: col, span: cell.span));
          children.add(KeyedSubtree(key: e.key, child: _wrap(e)));
        }
        col += cell.span;
      }
      rows.add(Band(columns: columns, gap: gap, slots: slots, children: children));
    }
    // Stretched cards fill their slot and centre their contents (see DashCard).
    return CardFill(
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
    );
  }

  Widget _wrap(GridEntry e) {
    final ed = editing;
    final card = e.card;
    if (ed == null || card == null) return e.child;
    if (!ed.active) {
      return GestureDetector(
        onLongPress: () {
          HapticFeedback.mediumImpact();
          ed.onStart();
        },
        child: e.child,
      );
    }
    return EditableCard(entry: e, card: card, editing: ed, onDragUpdate: onDragUpdate, onDragEnd: onDragEnd);
  }
}

/// A card in edit mode: drag it onto another card to move it; buttons to resize and hide it.
class EditableCard extends StatefulWidget {
  const EditableCard({
    super.key,
    required this.entry,
    required this.card,
    required this.editing,
    this.onDragUpdate,
    this.onDragEnd,
  });

  final GridEntry entry;
  final CardId card;
  final GridEditing editing;
  final ValueChanged<Offset>? onDragUpdate;
  final VoidCallback? onDragEnd;

  @override
  State<EditableCard> createState() => EditableCardState();
}

class EditableCardState extends State<EditableCard> {
  /// How much the card is scaled on screen (display mode scales cards to fit): the buttons
  /// are scaled back by it, so they stay a comfortable size to tap.
  double _screenScale = 1;

  void _checkScale(Duration _) {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final m = box.getTransformTo(null);
    final s = math.sqrt(m.entry(0, 0) * m.entry(0, 0) + m.entry(1, 0) * m.entry(1, 0));
    if (s > 0 && (s - _screenScale).abs() > 0.01) setState(() => _screenScale = s);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback(_checkScale);
    final t = PulseTheme.of(context);
    final radius = BorderRadius.circular(t.id == ThemeId.retro ? 4 : 18);
    return LayoutBuilder(
      builder: (context, c) {
        return DragTarget<CardId>(
          onWillAcceptWithDetails: (d) => d.data != widget.card,
          onAcceptWithDetails: (d) {
            HapticFeedback.selectionClick();
            widget.editing.onMove(d.data, widget.card);
          },
          builder: (context, candidates, _) {
            final hovered = candidates.isNotEmpty;
            final body = Stack(
              fit: StackFit.passthrough,
              children: [
                IgnorePointer(child: widget.entry.child),
                Positioned.fill(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      color: (hovered ? t.accent : t.background).withValues(alpha: hovered ? 0.22 : 0.35),
                      border: Border.all(
                        color: t.accent.withValues(alpha: hovered ? 1 : 0.6),
                        width: hovered ? 2.5 : 1.5,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: Transform.scale(
                    scale: 1 / _screenScale,
                    alignment: Alignment.topRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _SizeButton(
                          size: widget.entry.size,
                          onChanged: (z) => widget.editing.onResize(widget.card, z),
                        ),
                        const SizedBox(width: 6),
                        _RoundButton(
                          icon: Icons.visibility_off_outlined,
                          tooltip: 'Hide card',
                          onTap: () => widget.editing.onHide(widget.card),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
            return LongPressDraggable<CardId>(
              data: widget.card,
              delay: const Duration(milliseconds: 180),
              hapticFeedbackOnStart: true,
              onDragUpdate: (d) => widget.onDragUpdate?.call(d.globalPosition),
              onDragEnd: (_) => widget.onDragEnd?.call(),
              feedback: _DragGhost(label: widget.entry.label, width: c.maxWidth, radius: radius),
              childWhenDragging: Opacity(opacity: 0.3, child: body),
              child: body,
            );
          },
        );
      },
    );
  }
}

class _DragGhost extends StatelessWidget {
  const _DragGhost({required this.label, required this.width, required this.radius});

  final String label;
  final double width;
  final BorderRadius radius;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: width,
        height: 90,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: t.card.withValues(alpha: 0.92),
          borderRadius: radius,
          border: Border.all(color: t.accent, width: 2),
          boxShadow: [BoxShadow(color: t.accent.withValues(alpha: 0.35), blurRadius: 20)],
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: t.text, fontWeight: FontWeight.w700, fontSize: 15, fontFamily: t.fontFamily),
        ),
      ),
    );
  }
}

const kCardSizeNames = {CardSize.short: 'Short', CardSize.small: 'Small', CardSize.wide: 'Wide', CardSize.tall: 'Tall'};

const kCardSizeIcons = {
  CardSize.short: Icons.crop_7_5_rounded,
  CardSize.small: Icons.crop_square_rounded,
  CardSize.wide: Icons.crop_16_9_rounded,
  CardSize.tall: Icons.crop_portrait_rounded,
};

class _SizeButton extends StatelessWidget {
  const _SizeButton({required this.size, required this.onChanged});

  final CardSize size;
  final ValueChanged<CardSize> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return PopupMenuButton<CardSize>(
      tooltip: 'Card size',
      initialValue: size,
      onSelected: onChanged,
      itemBuilder: (_) => [
        for (final z in CardSize.values)
          PopupMenuItem(
            value: z,
            child: Row(children: [Icon(kCardSizeIcons[z]), const SizedBox(width: 12), Text(kCardSizeNames[z]!)]),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.fromLTRB(7, 6, 3, 6),
        decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(20)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(kCardSizeIcons[size], size: 18, color: t.background),
            Icon(Icons.arrow_drop_down_rounded, size: 18, color: t.background),
          ],
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: t.card,
        shape: CircleBorder(side: BorderSide(color: t.accent.withValues(alpha: 0.6))),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(icon, size: 18, color: t.text),
          ),
        ),
      ),
    );
  }
}

/// Where a card of a [Band] goes.
@immutable
class BandSlot {
  const BandSlot({required this.cell, required this.column, required this.span});

  /// Cards with the same cell index are stacked, in order.
  final int cell;
  final int column;
  final int span;

  @override
  bool operator ==(Object other) =>
      other is BandSlot && other.cell == cell && other.column == column && other.span == span;

  @override
  int get hashCode => Object.hash(cell, column, span);
}

/// One band of the dashboard: each card measured at its natural height, then all of them
/// stretched so every cell is as tall as the tallest (stacked cards share the extra room).
class Band extends MultiChildRenderObjectWidget {
  const Band({super.key, required this.columns, required this.gap, required this.slots, super.children});

  final int columns;
  final double gap;
  final List<BandSlot> slots;

  @override
  RenderBand createRenderObject(BuildContext context) => RenderBand(columns: columns, gap: gap, slots: slots);

  @override
  void updateRenderObject(BuildContext context, RenderBand renderObject) {
    renderObject
      ..columns = columns
      ..gap = gap
      ..slots = slots;
  }
}

class BandParentData extends ContainerBoxParentData<RenderBox> {}

class RenderBand extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, BandParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, BandParentData> {
  RenderBand({required this._columns, required this._gap, required this._slots});

  int _columns;
  double _gap;
  List<BandSlot> _slots;

  set columns(int v) {
    if (v == _columns) return;
    _columns = v;
    markNeedsLayout();
  }

  set gap(double v) {
    if (v == _gap) return;
    _gap = v;
    markNeedsLayout();
  }

  set slots(List<BandSlot> v) {
    if (_listEquals(v, _slots)) return;
    _slots = v;
    markNeedsLayout();
  }

  static bool _listEquals(List<BandSlot> a, List<BandSlot> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! BandParentData) child.parentData = BandParentData();
  }

  @override
  void performLayout() {
    final children = getChildrenAsList();
    final width = constraints.maxWidth;
    if (children.isEmpty || !width.isFinite) {
      size = constraints.constrain(Size(width.isFinite ? width : 0, 0));
      return;
    }
    final columns = math.max(1, _columns);
    final colW = math.max(0.0, (width - _gap * (columns - 1)) / columns);
    double widthOf(BandSlot s) => s.span * colW + (s.span - 1) * _gap;

    // 1. Natural heights.
    final natural = <double>[];
    final cellHeight = <int, double>{};
    final cellCount = <int, int>{};
    for (var i = 0; i < children.length; i++) {
      final s = _slots[i];
      children[i].layout(BoxConstraints.tightFor(width: widthOf(s)), parentUsesSize: true);
      final h = children[i].size.height;
      natural.add(h);
      final count = cellCount[s.cell] ?? 0;
      cellHeight[s.cell] = (cellHeight[s.cell] ?? 0) + h + (count > 0 ? _gap : 0);
      cellCount[s.cell] = count + 1;
    }
    final bandH = cellHeight.values.reduce(math.max);

    // 2. Stretch to the band's height and place.
    final y = <int, double>{};
    for (var i = 0; i < children.length; i++) {
      final s = _slots[i];
      final extra = (bandH - cellHeight[s.cell]!) / cellCount[s.cell]!;
      final h = natural[i] + extra;
      children[i].layout(BoxConstraints.tightFor(width: widthOf(s), height: h), parentUsesSize: true);
      final top = y[s.cell] ?? 0;
      (children[i].parentData! as BandParentData).offset = Offset(s.column * (colW + _gap), top);
      y[s.cell] = top + h + _gap;
    }
    size = constraints.constrain(Size(width, bandH));
  }

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => 0;

  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  double computeMaxIntrinsicHeight(double width) => 0;
}

/// The scrolling dashboard. While a card is dragged near its top or bottom edge, it scrolls.
class DashboardGrid extends StatefulWidget {
  const DashboardGrid({
    super.key,
    required this.entries,
    this.gap = 12,
    this.padding = const EdgeInsets.all(12),
    this.editing,
  });

  final List<GridEntry> entries;
  final double gap;
  final EdgeInsets padding;
  final GridEditing? editing;

  @override
  State<DashboardGrid> createState() => _DashboardGridState();
}

class _DashboardGridState extends State<DashboardGrid> {
  final _controller = ScrollController();
  final _viewport = GlobalKey();
  Timer? _scroll;
  double _speed = 0;

  @override
  void dispose() {
    _scroll?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onDragUpdate(Offset global) {
    final box = _viewport.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final y = box.globalToLocal(global).dy;
    const edge = 80.0;
    final h = box.size.height;
    _speed = y < edge ? -(edge - y) / edge * 14 : (y > h - edge ? (y - (h - edge)) / edge * 14 : 0);
    if (_speed == 0) {
      _scroll?.cancel();
      _scroll = null;
    } else {
      _scroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
        if (!_controller.hasClients) return;
        final p = _controller.position;
        final to = (p.pixels + _speed).clamp(p.minScrollExtent, p.maxScrollExtent);
        if (to != p.pixels) _controller.jumpTo(to);
      });
    }
  }

  void _onDragEnd() {
    _scroll?.cancel();
    _scroll = null;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        key: _viewport,
        controller: _controller,
        padding: widget.padding,
        child: GridBody(
          entries: widget.entries,
          columns: columnsForWidth(c.maxWidth),
          gap: widget.gap,
          editing: widget.editing,
          onDragUpdate: _onDragUpdate,
          onDragEnd: _onDragEnd,
        ),
      ),
    );
  }
}
