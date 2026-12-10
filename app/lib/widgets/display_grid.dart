import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Display mode's grid: equal cells, row by row (a short last row's cards share its full
/// width), every card stretched to its cell and scaled up by the *same* factor, so gauges,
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
    super.children,
  });

  final int columns;
  final double gap;
  final double baseWidth;

  @override
  RenderDisplayGrid createRenderObject(BuildContext context) =>
      RenderDisplayGrid(columns: columns, gap: gap, baseWidth: baseWidth);

  @override
  void updateRenderObject(BuildContext context, RenderDisplayGrid renderObject) {
    renderObject
      ..columns = columns
      ..gap = gap
      ..baseWidth = baseWidth;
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
}

class RenderDisplayGrid extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, DisplayGridParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, DisplayGridParentData> {
  RenderDisplayGrid({required this._columns, required this._gap, required this._baseWidth});

  int _columns;
  double _gap;
  double _baseWidth;
  double _scale = 1;

  /// The factor every card is drawn at (1 = natural size).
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

    // One scale for all: the smallest any card needs.
    var s = double.infinity;
    for (final c in children) {
      s = math.min(s, _fitScale(c, (c.parentData! as DisplayGridParentData).cell));
    }
    _scale = s;

    // Natural heights at the final width, to centre each row's contents together.
    final natural = <double>[
      for (final c in children)
        () {
          c.layout(
            BoxConstraints.tightFor(width: (c.parentData! as DisplayGridParentData).cell.width / s),
            parentUsesSize: true,
          );
          return c.size.height;
        }(),
    ];
    for (var i = 0; i < n; i++) {
      final row = i ~/ columns;
      final rowMax = natural.sublist(row * columns, math.min(n, (row + 1) * columns)).reduce(math.max);
      final c = children[i];
      final pd = c.parentData! as DisplayGridParentData;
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
    final o = (child.parentData! as DisplayGridParentData).offset;
    return Matrix4.translationValues(o.dx, o.dy, 0)..scaleByDouble(_scale, _scale, 1, 1);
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
        Matrix4.diagonal3Values(_scale, _scale, 1),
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
