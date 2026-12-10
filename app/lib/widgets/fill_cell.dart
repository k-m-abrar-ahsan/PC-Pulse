import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Shows [child] as large as possible in the space it is given, with its frame stretched
/// to that space's shape.
///
/// The child is first laid out at [baseWidth] to learn its natural height. It is then laid
/// out again at the space's aspect ratio (never shorter than its natural height, never
/// narrower than [baseWidth]) and scaled to fill the space exactly. Text, gauges and
/// sparklines are scaled together, so a card in a big cell reads from across the room.
class FillCell extends SingleChildRenderObjectWidget {
  const FillCell({super.key, this.baseWidth = 240, super.child});

  final double baseWidth;

  @override
  RenderFillCell createRenderObject(BuildContext context) => RenderFillCell(baseWidth);

  @override
  void updateRenderObject(BuildContext context, RenderFillCell renderObject) {
    renderObject.baseWidth = baseWidth;
  }
}

class RenderFillCell extends RenderProxyBox {
  RenderFillCell(this._baseWidth);

  double _baseWidth;
  double _scale = 1;
  Offset _shift = Offset.zero;

  set baseWidth(double v) {
    if (v == _baseWidth) return;
    _baseWidth = v;
    markNeedsLayout();
  }

  /// The scale applied to the child (1 = natural size).
  double get scale => _scale;

  @override
  void performLayout() {
    size = constraints.biggest;
    final c = child;
    if (c == null || size.isEmpty || !size.isFinite) {
      _scale = 1;
      _shift = Offset.zero;
      c?.layout(BoxConstraints.tight(Size.zero));
      return;
    }
    final aspect = size.width / size.height;
    // Widen the child until its natural height fits the cell's shape. Gauges grow with
    // width, so measure again at each width (it settles within a step or two).
    var w = _baseWidth;
    var h = 0.0;
    for (var i = 0; i < 4; i++) {
      c.layout(BoxConstraints.tightFor(width: w), parentUsesSize: true);
      h = c.size.height;
      if (h <= w / aspect + 0.5) break;
      w = h * aspect;
    }
    // Content of height h fits at width w; give it at least the cell's shape.
    final target = Size(w, math.max(h, w / aspect));
    c.layout(BoxConstraints.tight(target), parentUsesSize: true);
    _scale = math.min(size.width / target.width, size.height / target.height);
    _shift = Offset((size.width - target.width * _scale) / 2, (size.height - target.height * _scale) / 2);
  }

  Matrix4 get _transform =>
      Matrix4.translationValues(_shift.dx, _shift.dy, 0)..scaleByDouble(_scale, _scale, 1, 1);

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      (context, offset) => context.paintChild(c, offset),
      oldLayer: layer as TransformLayer?,
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.multiply(_transform);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null) return false;
    return result.addWithPaintTransform(
      transform: _transform,
      position: position,
      hitTest: (result, p) => c.hitTest(result, position: p),
    );
  }

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => 0;

  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  double computeMaxIntrinsicHeight(double width) => 0;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;
}
