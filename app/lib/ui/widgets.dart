import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../core/fleet.dart';
import '../core/format.dart';
import '../core/levels.dart';
import '../core/readings.dart';
import '../core/session.dart';
import 'theme.dart';
import 'trend.dart';

class StatusMark extends StatelessWidget {
  const StatusMark(this.machine, {super.key});
  final Machine machine;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final loading = machine.loading;
    return Semantics(
      label: loading ? 'Actualizando' : machine.condition.label,
      child: SizedBox.square(
        dimension: 12,
        child: switch (machine.condition) {
          Condition.live => Icon(Icons.circle, size: 11, color: palette.online),
          Condition.offline => Icon(Icons.circle_outlined, size: 11, color: palette.secondary),
          // Warm colors are only for readings that need attention.
          _ when loading => Padding(
            padding: const EdgeInsets.all(1),
            child: CircularProgressIndicator(
              strokeWidth: 1.6,
              color: palette.secondary,
              backgroundColor: palette.track,
            ),
          ),
          _ => Icon(Icons.schedule, size: 12, color: palette.secondary),
        },
      ),
    );
  }
}

class UsageBar extends StatelessWidget {
  const UsageBar({super.key, required this.value, required this.color, this.reserved = 0});
  final double? value;
  final Color color;
  final double reserved;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    Widget bar(double percent, Color color) => FractionallySizedBox(
      widthFactor: (percent / 100).clamp(0.0, 1.0),
      alignment: Alignment.centerLeft,
      child: DecoratedBox(
        decoration: ShapeDecoration(shape: const StadiumBorder(), color: color),
      ),
    );
    return SizedBox(
      height: 6,
      child: Stack(
        fit: StackFit.expand,
        children: [
          bar(100, palette.track),
          if (value != null && reserved > 0) bar(value! + reserved, palette.secondary.withValues(alpha: 0.5)),
          if (value != null) bar(value!, color),
        ],
      ),
    );
  }
}

class Meter extends StatelessWidget {
  const Meter({super.key, required this.label, required this.value, required this.color});
  final String label;
  final double? value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final level = ReadingLevel.utilization(value);
    return Semantics(
      label: '$label ${percent(value)}, ${level.label}',
      excludeSemantics: true,
      child: Row(
        children: [
          Text(
            label,
            style: reading(12, weight: FontWeight.w500, color: palette.text(level, palette.secondary)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: UsageBar(value: value, color: palette.fill(level, color)),
          ),
          const SizedBox(width: 8),
          Text(percent(value), style: reading(14, color: palette.text(level))),
        ],
      ),
    );
  }
}

/// Capacity used and free space have independent warnings.
class DiskDetail extends StatelessWidget {
  const DiskDetail({
    super.key,
    required this.title,
    required this.free,
    required this.usage,
    this.subtitle,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final double? free;
  final DiskUsage? usage;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final usage = this.usage;
    final level = ReadingLevel.utilization(usage?.percent);
    final space = ReadingLevel.freeSpace(free);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              flex: 3,
              child: Row(
                children: [
                  Flexible(
                    child: Text(title, style: reading(15), overflow: TextOverflow.ellipsis),
                  ),
                  ?trailing,
                  if (subtitle != null) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        subtitle!,
                        style: TextStyle(fontSize: 12, color: palette.secondary),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (usage != null)
              Flexible(
                flex: 2,
                child: Align(
                  alignment: Alignment.centerRight,
                  heightFactor: 1,
                  child: LevelReading(text: diskPercent(usage), level: level),
                ),
              ),
          ],
        ),
        if (usage != null) ...[
          const SizedBox(height: 8),
          UsageBar(
            value: usage.percent,
            color: palette.fill(level, palette.cpu),
            reserved: usage.reservedGiB / usage.totalGiB * 100,
          ),
        ],
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 12,
            alignment: WrapAlignment.spaceBetween,
            children: [
              if (usage != null) Text(usedSpace(usage), style: reading(13, weight: FontWeight.w500)),
              Text(
                '${freeSpace(free)}${space.needsAttention ? ' · ${space.label}' : ''}',
                style: reading(13, weight: FontWeight.w500, color: palette.text(space, palette.secondary)),
              ),
              if (usage != null && usage.reservedGiB >= 0.05)
                Text(
                  '${number(usage.reservedGiB)} GiB reservados',
                  style: reading(13, weight: FontWeight.w500, color: palette.secondary),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class LevelReading extends StatelessWidget {
  const LevelReading({super.key, required this.text, required this.level});
  final String text;
  final ReadingLevel level;

  @override
  Widget build(BuildContext context) {
    final color = Palette.of(context).text(level);
    return Text.rich(
      TextSpan(
        children: [
          if (level.needsAttention)
            TextSpan(
              text: '${level.label}  ',
              style: reading(12, weight: FontWeight.w500, color: color),
            ),
          TextSpan(
            text: text,
            style: reading(17, color: color),
          ),
        ],
      ),
      textAlign: TextAlign.end,
    );
  }
}

/// One square per logical processor, as in the Mac app.
class LogicalCpus extends StatelessWidget {
  const LogicalCpus({super.key, required this.values, required this.samples});
  final List<double?> values;
  final List<Sample> samples;

  /// Even rows for 4, 6, 8, 10 and 16 processors.
  static int columns(int count) {
    final rows = max(1, (count + 7) ~/ 8);
    return max(1, (count + rows - 1) ~/ rows);
  }

  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    final count = columns(values.length);
    return GridView.builder(
      shrinkWrap: true,
      primary: false,
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: values.length,
      // Small machines keep the size of a tile instead of filling the width.
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: max(4, count),
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      ),
      itemBuilder: (context, index) {
        final level = ReadingLevel.utilization(values[index]);
        return Semantics(
          label: 'Procesador lógico ${index + 1}, ${percent(values[index])}, ${level.label}',
          excludeSemantics: true,
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: palette.primary.withValues(alpha: 0.04),
              border: Border.all(color: palette.primary.withValues(alpha: 0.08), width: 0.5),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              children: [
                Expanded(
                  flex: 2,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      percent(values[index]),
                      style: reading(count >= 7 ? 11 : 14, color: palette.text(level)),
                    ),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Trend(
                    samples: samples,
                    color: palette.cpu,
                    style: TrendStyle.processor,
                    // Never attribute a reading to another processor after a change.
                    value: (sample) {
                      final all = sample.cpu?.logical;
                      return all != null && all.length == values.length ? all[index] : null;
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Repeats a request while it is on screen.
class Polling<T> extends StatefulWidget {
  const Polling({super.key, required this.every, required this.load, this.cancel, required this.builder});
  final Duration every;
  final Future<T> Function() load;
  final VoidCallback? cancel;
  final Widget Function(BuildContext context, PollingState<T> state) builder;

  @override
  State<Polling<T>> createState() => PollingState<T>();
}

class PollingState<T> extends State<Polling<T>> {
  T? data;
  AgentError? error;
  bool paused = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.cancel?.call();
    super.dispose();
  }

  void togglePause() {
    setState(() => paused = !paused);
    paused ? _timer?.cancel() : reload();
  }

  Future<void> reload() async {
    _timer?.cancel();
    T? next;
    AgentError? failure;
    try {
      next = await widget.load();
    } on AgentError catch (error) {
      failure = error;
    }
    if (!mounted) return;
    if (!paused) {
      setState(() {
        error = failure;
        data = next;
      });
      _timer?.cancel();
      _timer = Timer(widget.every, reload);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, this);
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: Palette.of(context).surface,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index > 0) const Divider(indent: 16, endIndent: 16),
          child,
        ],
      ],
    ),
  );
}
