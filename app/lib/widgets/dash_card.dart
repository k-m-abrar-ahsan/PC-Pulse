import 'package:flutter/material.dart';

import '../models/snapshot.dart';
import '../state/app_settings.dart';
import '../state/history.dart';
import '../state/thresholds.dart';
import '../theme/pulse_theme.dart';
import 'gauges.dart';

/// Everything a dashboard card needs. Built once per frame by the dashboard, and by
/// tests directly from demo data.
class DashData {
  const DashData({
    required this.snapshot,
    required this.history,
    required this.settings,
    this.stale = false,
    this.intervalMs = 1000,
    this.onShowWarnings,
  });

  final Snapshot snapshot;
  final History history;
  final AppSettings settings;
  final bool stale;
  final int intervalMs;

  /// Opens the agent's warnings (linked from hidden or missing sensors).
  final void Function(BuildContext context)? onShowWarnings;

  Thresholds get thresholds => settings.thresholds;

  /// How many samples cover [seconds] at the current interval.
  int samplesFor(int seconds) => (seconds * 1000 / intervalMs).round().clamp(2, history.capacity);
}

/// The frame shared by all cards: title row, stale dimming, and a gentle pulse plus a
/// warning icon when something is critical (so colour is never the only signal).
/// Marks a subtree whose cards get a fixed size (display mode): they then fill it instead of
/// taking their natural height.
class CardFill extends InheritedWidget {
  const CardFill({super.key, required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<CardFill>() != null;

  @override
  bool updateShouldNotify(CardFill oldWidget) => false;
}

class DashCard extends StatelessWidget {
  const DashCard({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.trailing,
    this.level = Level.normal,
    this.stale = false,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 16),
  });

  final String title;
  final IconData icon;
  final Widget child;
  final Widget? trailing;
  final Level level;
  final bool stale;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final levelColor = t.levels.of(level);
    final fillMode = CardFill.of(context);
    Widget frame(bool fill) => Container(
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(t.id == ThemeId.retro ? 4 : 18),
        border: Border.all(color: level == Level.normal ? t.cardBorder : levelColor.withValues(alpha: 0.7)),
        boxShadow: t.glow && level != Level.normal
            ? [BoxShadow(color: levelColor.withValues(alpha: 0.25), blurRadius: 18)]
            : null,
      ),
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: t.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: smallStyle(context, size: 12, weight: FontWeight.w700, color: t.textDim)
                      .copyWith(letterSpacing: 1.2),
                ),
              ),
              if (stale) ...[
                Text('STALE', style: smallStyle(context, size: 11, color: t.levels.warn, weight: FontWeight.w700)),
                const SizedBox(width: 6),
              ],
              if (level != Level.normal) LevelBadge(level: level),
              ?trailing,
            ],
          ),
          const SizedBox(height: 12),
          if (fill)
            // The body takes its natural height (bodies are Columns that would stretch) and
            // sits right under the title, so gauges in a row of cards line up.
            Expanded(
              child: OverflowBox(
                minHeight: 0,
                maxHeight: double.infinity,
                alignment: Alignment.topCenter,
                child: child,
              ),
            )
          else
            child,
        ],
      ),
    );
    // In fill mode, fill only when the height is fixed (it is measured unbounded first).
    final card = fillMode
        ? LayoutBuilder(builder: (context, c) => frame(c.hasBoundedHeight))
        : frame(false);
    return RepaintBoundary(
      child: AnimatedOpacity(
        opacity: stale ? 0.45 : 1,
        duration: const Duration(milliseconds: 300),
        child: level == Level.critical ? Pulse(child: card) : card,
      ),
    );
  }
}

/// Icon + text for warning/critical states.
class LevelBadge extends StatelessWidget {
  const LevelBadge({super.key, required this.level, this.compact = false});

  final Level level;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    final c = t.levels.of(level);
    final label = level == Level.critical ? 'CRITICAL' : 'HIGH';
    return Semantics(
      label: label,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(level == Level.critical ? Icons.warning_rounded : Icons.error_outline_rounded, size: 16, color: c),
        if (!compact) ...[
          const SizedBox(width: 3),
          Text(label, style: smallStyle(context, size: 11, color: c, weight: FontWeight.w800)),
        ],
      ]),
    );
  }
}

/// Gentle breathing opacity for critical values.
class Pulse extends StatefulWidget {
  const Pulse({super.key, required this.child});

  final Widget child;

  @override
  State<Pulse> createState() => _PulseState();
}

class _PulseState extends State<Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween<double>(begin: 1, end: 0.72).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut)),
        child: widget.child,
      );
}

/// A small label/value pair: `CLOCK 4.45 GHz`.
class StatPair extends StatelessWidget {
  const StatPair({super.key, required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label.toUpperCase(), style: smallStyle(context, size: 10.5).copyWith(letterSpacing: 1)),
        const SizedBox(height: 2),
        Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: smallStyle(context, size: 15, color: valueColor ?? t.text, weight: FontWeight.w600)),
      ],
    );
  }
}

/// "Temperature unavailable (i)": a hidden sensor, linked to the agent's warnings.
class UnavailableHint extends StatelessWidget {
  const UnavailableHint({super.key, required this.text, this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = PulseTheme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.info_outline_rounded, size: 14, color: t.textDim),
          const SizedBox(width: 4),
          Flexible(child: Text(text, style: smallStyle(context, size: 12))),
        ]),
      ),
    );
  }
}
