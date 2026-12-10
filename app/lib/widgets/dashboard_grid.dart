import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Column count for the dashboard width: 2 on a portrait phone, 3-4 wider.
int columnsForWidth(double width) {
  if (width < 640) return 2;
  if (width < 1100) return 3;
  return 4;
}

class GridEntry {
  const GridEntry({required this.key, required this.child, this.weight = 3, this.wide = false});

  final Key key;
  final Widget child;

  /// Rough relative height, used to balance the columns.
  final double weight;

  /// Spans the full width when there are only two columns (sparklines, drive lists).
  final bool wide;
}

/// Splits entries into rows of full-width cards and masonry blocks, keeping the user's
/// order. Each block assigns a card to the currently shortest column.
List<Object> planLayout(List<GridEntry> entries, int columns) {
  final plan = <Object>[]; // GridEntry (full width) or List<List<GridEntry>> (block)
  List<List<GridEntry>>? block;
  List<double>? heights;
  for (final e in entries) {
    if (columns == 2 && e.wide) {
      plan.add(e);
      block = null;
      continue;
    }
    if (block == null) {
      block = List.generate(columns, (_) => <GridEntry>[]);
      heights = List.filled(columns, 0);
      plan.add(block);
    }
    var target = 0;
    for (var i = 1; i < columns; i++) {
      if (heights![i] < heights[target]) target = i;
    }
    block[target].add(e);
    heights![target] += e.weight;
  }
  // A card left alone in its block would leave the other columns empty: give it the row.
  return [
    for (final item in plan)
      if (item is List<List<GridEntry>> && item.expand((c) => c).length == 1) item.expand((c) => c).first else item,
  ];
}

/// Column count for display mode: the one whose cells come closest to the cards' natural
/// shape (taller than wide), so the cards end up as large as possible.
int displayColumns(int cards, Size screen) {
  if (cards <= 1) return 1;
  const cardAspect = 0.75; // width / height of a typical gauge card
  var best = 1;
  var bestScore = double.infinity;
  for (var c = 1; c <= math.min(cards, 4); c++) {
    final rows = (cards / c).ceil();
    final cellAspect = (screen.width / c) / (screen.height / rows);
    // Penalise empty cells a little, so 3 cards don't pick a 2x2 grid.
    final score = (math.log(cellAspect / cardAspect)).abs() + 0.15 * (rows * c - cards);
    if (score < bestScore) {
      bestScore = score;
      best = c;
    }
  }
  return best;
}

/// The cards laid out in [columns] columns, without scrolling (it takes its natural height).
class GridBody extends StatelessWidget {
  const GridBody({super.key, required this.entries, required this.columns, this.gap = 12});

  final List<GridEntry> entries;
  final int columns;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final plan = planLayout(entries, columns);
    final rows = <Widget>[];
    for (final item in plan) {
      if (rows.isNotEmpty) rows.add(SizedBox(height: gap));
      if (item is GridEntry) {
        rows.add(KeyedSubtree(key: item.key, child: item.child));
      } else {
        final cols = item as List<List<GridEntry>>;
        rows.add(Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < cols.length; i++) ...[
              if (i > 0) SizedBox(width: gap),
              Expanded(
                child: Column(children: [
                  for (var j = 0; j < cols[i].length; j++) ...[
                    if (j > 0) SizedBox(height: gap),
                    KeyedSubtree(key: cols[i][j].key, child: cols[i][j].child),
                  ],
                ]),
              ),
            ],
          ],
        ));
      }
    }
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }
}

class DashboardGrid extends StatelessWidget {
  const DashboardGrid({super.key, required this.entries, this.gap = 12, this.padding = const EdgeInsets.all(12)});

  final List<GridEntry> entries;
  final double gap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        padding: padding,
        child: GridBody(entries: entries, columns: columnsForWidth(c.maxWidth), gap: gap),
      ),
    );
  }
}
