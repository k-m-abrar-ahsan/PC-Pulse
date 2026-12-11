import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A card's size in display-mode grid cells: (columns, half rows). A one-cell card is
/// [kOneCell]; half rows let two short cards share one cell's height.
typedef CellSpan = (int, int);

const CellSpan kOneCell = (1, 2);

/// Where each card goes: (column, row, columns, rows), in cells.
typedef CellPlace = (int, int, int, int);

/// Places cards of the given [spans] in [columns] columns: each takes the first free spot,
/// top to bottom, left to right, so a tall card leaves room beside it for the cards after it.
/// A span wider than the grid is narrowed to fit.
List<CellPlace> packCells(List<CellSpan> spans, int columns) {
  columns = math.max(1, columns);
  final taken = <List<bool>>[];
  bool free(int c, int r, int w, int h) {
    for (var y = r; y < r + h; y++) {
      if (y >= taken.length) continue;
      for (var x = c; x < c + w; x++) {
        if (taken[y][x]) return false;
      }
    }
    return true;
  }

  final out = <CellPlace>[];
  for (final (sw, sh) in spans) {
    final w = math.min(math.max(1, sw), columns);
    final h = math.max(1, sh);
    for (var r = 0;; r++) {
      final c = [for (var c = 0; c + w <= columns; c++) c].where((c) => free(c, r, w, h)).firstOrNull;
      if (c == null) continue;
      while (taken.length < r + h) {
        taken.add(List.filled(columns, false));
      }
      for (var y = r; y < r + h; y++) {
        for (var x = c; x < c + w; x++) {
          taken[y][x] = true;
        }
      }
      out.add((c, r, w, h));
      break;
    }
  }
  return out;
}

/// Rows a packing uses.
int packedRows(List<CellPlace> places) => places.fold(0, (m, p) => math.max(m, p.$2 + p.$4));

/// Column count for display mode: the one whose cells come closest to the cards' natural
/// shape (taller than wide), so the cards end up as large as possible.
int displayColumnsFor(List<CellSpan> spans, Size screen) {
  if (spans.length <= 1) return 1;
  final widths = spans.fold(0, (a, s) => a + s.$1);
  const cardAspect = 0.75; // width / height of a typical gauge card
  // Sized cards were placed on purpose: an empty cell next to them costs more.
  final emptyCost = spans.any((s) => s != kOneCell) ? 0.6 : 0.15;
  var best = 1;
  var bestScore = double.infinity;
  for (var c = 1; c <= math.min(widths, 4); c++) {
    final places = packCells(spans, c);
    final rows = packedRows(places); // half rows
    final used = places.fold(0, (a, p) => a + p.$3 * p.$4);
    final cellAspect = (screen.width / c) / (screen.height / (rows / 2));
    // Penalise empty cells, so 3 cards don't pick a 2x2 grid.
    final score = (math.log(cellAspect / cardAspect)).abs() + emptyCost * (rows * c - used) / 2;
    if (score < bestScore) {
      bestScore = score;
      best = c;
    }
  }
  return best;
}

/// Display mode's grid: equal cells, row by row (a short last row's cards share its full
/// width), every card stretched to its cell and scaled up by the *same* factor (per cell size, when cards are sized), so gauges,
/// numbers and titles are the same size everywhere.
///
/// Card contents (in a [DisplayBodySlot]) are centred per row: the row's tallest card is
/// centred in its cell and the others get the same offset, so gauges in a row line up.
///
/// Each card is measured at [baseWidth] and widened until its natural height fits its cell's
/// shape; the common scale is the smallest that lets every card fit.
class DisplayGrid extends MultiChildRenderObjectWidget {
  const DisplayGrid({
    super.key,
    required this.columns,
    this.gap = 8,
    this.baseWidth = 240,
    this.spans,
    super.children,
  });

  final int columns;

  /// Each child's size in cells; null: all one cell (a short last row then shares its width).
  final List<CellSpan>? spans;
  final double gap;
  final double baseWidth;

  @override
  RenderDisplayGrid createRenderObject(BuildContext context) =>
      RenderDisplayGrid(columns: columns, gap: gap, baseWidth: baseWidth, spans: spans);

  @override
  void updateRenderObject(BuildContext context, RenderDisplayGrid renderObject) {
    renderObject
      ..columns = columns
      ..gap = gap
      ..baseWidth = baseWidth
      ..spans = spans;
  }
}

class DisplayGridParentData extends ContainerBoxParentData<RenderBox> {
  /// The cell this child fills (offset is the cell's top left).
  Size cell = Size.zero;

  /// How far this card's contents move down (in its own, unscaled units) so the row's
  /// contents are centred together.
  double contentShift = 0;

  /// The body slots inside this card, repainted when [contentShift] changes.
  final Set<RenderDisplayBodySlot> slots = {};

  /// The factor this card is drawn at (1 = natural size).
  double scale = 1;
}

class RenderDisplayGrid extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, DisplayGridParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, DisplayGridParentData> {
  RenderDisplayGrid({required this._columns, required this._gap, required this._baseWidth, this._spans});

  int _columns;
  double _gap;
  double _baseWidth;
  double _scale = 1;
  List<CellSpan>? _spans;

  set spans(List<CellSpan>? v) {
    if (listEquals(v, _spans)) return;
    _spans = v;
    markNeedsLayout();
  }

  /// The factor the one-cell cards are drawn at (1 = natural size); bigger cards may be
  /// drawn larger.
  double get scale => _scale;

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

  set baseWidth(double v) {
    if (v == _baseWidth) return;
    _baseWidth = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! DisplayGridParentData) child.parentData = DisplayGridParentData();
  }

  /// The smallest scale at which [child] fits a [cell]: widen it from [baseWidth] until its
  /// natural height fits the cell's shape (gauges grow with width, so measure each time).
  double _fitScale(RenderBox child, Size cell) {
    final aspect = cell.width / cell.height;
    var w = _baseWidth;
    var h = 0.0;
    for (var i = 0; i < 4; i++) {
      child.layout(BoxConstraints.tightFor(width: w), parentUsesSize: true);
      h = child.size.height;
      if (h <= w / aspect + 0.5) break;
      w = h * aspect;
    }
    return math.min(cell.width / w, cell.height / h);
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final children = getChildrenAsList();
    final n = children.length;
    if (n == 0 || size.isEmpty || !size.isFinite) return;
    final spans = _spans;
    if (spans != null && spans.length == n && spans.any((s) => s != kOneCell)) {
      // Sized cards: pack them into a grid of equal cells.
      final columns = math.max(1, _columns);
      final places = packCells(spans, columns);
      final rows = packedRows(places);
      final cellW = (size.width - _gap * (columns - 1)) / columns;
      final cellH = (size.height - _gap * (rows - 1)) / rows;
      if (cellW <= 0 || cellH <= 0) return;
      for (var i = 0; i < n; i++) {
        final (c, r, w, h) = places[i];
        (children[i].parentData! as DisplayGridParentData)
          ..cell = Size(w * cellW + (w - 1) * _gap, h * cellH + (h - 1) * _gap)
          ..offset = Offset(c * (cellW + _gap), r * (cellH + _gap));
      }
    } else {
      final columns = math.max(1, math.min(_columns, n));
      final rows = (n / columns).ceil();
      final cellH = (size.height - _gap * (rows - 1)) / rows;
      if (cellH <= 0) return;

      // Cells, row by row.
      for (var i = 0; i < n; i++) {
        final row = i ~/ columns;
        final inRow = math.min(columns, n - row * columns);
        final col = i - row * columns;
        final cellW = (size.width - _gap * (inRow - 1)) / inRow;
        final pd = children[i].parentData! as DisplayGridParentData
          ..cell = Size(cellW, cellH)
          ..offset = Offset(col * (cellW + _gap), row * (cellH + _gap));
        assert(pd.cell.width > 0);
      }
    }

    // One scale per cell size: the smallest any card of that size needs, so cards of a size
    // match (all of them, when every card is one cell) and a bigger card gets bigger contents.
    (double, double) sizeOf(RenderBox c) {
      final cell = (c.parentData! as DisplayGridParentData).cell;
      return (cell.width.roundToDouble(), cell.height.roundToDouble());
    }

    final scales = <(double, double), double>{};
    for (final c in children) {
      final k = sizeOf(c);
      scales[k] = math.min(scales[k] ?? double.infinity, _fitScale(c, (c.parentData! as DisplayGridParentData).cell));
    }
    _scale = scales.values.reduce(math.min);
    for (final c in children) {
      (c.parentData! as DisplayGridParentData).scale = scales[sizeOf(c)]!;
    }

    // Natural heights at the final width, to centre each row's contents together.
    final natural = <double>[
      for (final c in children)
        () {
          final pd = c.parentData! as DisplayGridParentData;
          c.layout(BoxConstraints.tightFor(width: pd.cell.width / pd.scale), parentUsesSize: true);
          return c.size.height;
        }(),
    ];
    // Cards sharing a row (same top and cell size) centre their contents together.
    (double, double, double) rowOf(RenderBox c) {
      final pd = c.parentData! as DisplayGridParentData;
      final (w, h) = sizeOf(c);
      return (pd.offset.dy.roundToDouble(), w, h);
    }

    for (var i = 0; i < n; i++) {
      final c = children[i];
      final row = rowOf(c);
      var rowMax = 0.0;
      for (var j = 0; j < n; j++) {
        if (rowOf(children[j]) == row) rowMax = math.max(rowMax, natural[j]);
      }
      final pd = c.parentData! as DisplayGridParentData;
      final s = pd.scale;
      final shift = math.max(0.0, (pd.cell.height / s - rowMax) / 2);
      if ((shift - pd.contentShift).abs() > 0.1) {
        pd.contentShift = shift;
        for (final slot in pd.slots) {
          if (slot.attached) slot.markNeedsPaint();
        }
      }
      c.layout(BoxConstraints.tight(pd.cell / s), parentUsesSize: true);
    }
  }

  Matrix4 _transformFor(RenderBox child) {
    final pd = child.parentData! as DisplayGridParentData;
    final o = pd.offset;
    return Matrix4.translationValues(o.dx, o.dy, 0)..scaleByDouble(pd.scale, pd.scale, 1, 1);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    var child = firstChild;
    while (child != null) {
      final c = child;
      final pd = c.parentData! as DisplayGridParentData;
      context.pushTransform(
        needsCompositing,
        offset + pd.offset,
        Matrix4.diagonal3Values(pd.scale, pd.scale, 1),
        (context, o) => context.paintChild(c, o),
      );
      child = pd.nextSibling;
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(_transformFor(child));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    var child = lastChild;
    while (child != null) {
      final c = child;
      final hit = result.addWithPaintTransform(
        transform: _transformFor(c),
        position: position,
        hitTest: (result, p) => c.hitTest(result, position: p),
      );
      if (hit) return true;
      child = (c.parentData! as DisplayGridParentData).previousSibling;
    }
    return false;
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => 0;

  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  double computeMaxIntrinsicHeight(double width) => 0;
}

/// Holds a display-mode card's contents. Takes all the space it is given, lays its child out
/// at natural height and places it at the offset its [DisplayGrid] chose for the row (centred
/// if it is not in one).
class DisplayBodySlot extends SingleChildRenderObjectWidget {
  const DisplayBodySlot({super.key, super.child});

  @override
  RenderDisplayBodySlot createRenderObject(BuildContext context) => RenderDisplayBodySlot();
}

class RenderDisplayBodySlot extends RenderProxyBox {
  DisplayGridParentData? _cardData;

  @override
  void detach() {
    _cardData?.slots.remove(this);
    _cardData = null;
    super.detach();
  }

  /// The grid data of the card this slot is in (found once, by walking up to the grid).
  DisplayGridParentData? _findCardData() {
    RenderObject node = this;
    while (node.parent != null) {
      final parent = node.parent!;
      if (parent is RenderDisplayGrid) {
        final pd = node.parentData;
        return pd is DisplayGridParentData ? pd : null;
      }
      node = parent;
    }
    return null;
  }

  double get _dy {
    final c = child;
    if (c == null) return 0;
    final room = math.max(0.0, size.height - c.size.height);
    final data = _cardData ??= (_findCardData()?..slots.add(this));
    return data == null ? room / 2 : math.min(data.contentShift, room);
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    child?.layout(BoxConstraints.tightFor(width: size.width), parentUsesSize: true);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c != null) context.paintChild(c, offset + Offset(0, _dy));
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(0, _dy, 0, 1);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null) return false;
    return result.addWithPaintOffset(
      offset: Offset(0, _dy),
      position: position,
      hitTest: (result, p) => c.hitTest(result, position: p),
    );
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;
}
