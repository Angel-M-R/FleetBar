import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/levels.dart';
import '../core/readings.dart';
import 'theme.dart';

enum TrendStyle { detail, sparkline, processor }

/// A plot of the recent samples. Each stretch keeps the color of its own level,
/// so an earlier peak stays visible after recovery. Gaps are left empty.
class Trend extends StatefulWidget {
  const Trend({
    super.key,
    required this.samples,
    required this.value,
    required this.color,
    this.level = ReadingLevel.utilization,
    this.format = percent,
    this.ceiling = 100,
    this.style = TrendStyle.detail,
  });

  final List<Sample> samples;
  final double? Function(Sample) value;
  final Color color;
  final ReadingLevel Function(double?) level;
  final String Function(double?) format;
  final double ceiling;
  final TrendStyle style;

  @override
  State<Trend> createState() => _TrendState();
}

class _TrendState extends State<Trend> {
  double? _cursor;

  @override
  Widget build(BuildContext context) {
    final plot = CustomPaint(
      size: Size.infinite,
      painter: _TrendPainter(widget, Palette.of(context), _cursor, MediaQuery.textScalerOf(context)),
    );
    if (widget.style != TrendStyle.detail) return ExcludeSemantics(child: plot);
    void move(double x) => setState(() => _cursor = x);
    void clear() => setState(() => _cursor = null);
    final values = [for (final sample in widget.samples) ?widget.value(sample)];
    return Semantics(
      label: values.isEmpty
          ? 'Sin lecturas recientes'
          : 'Últimos cinco minutos: entre ${widget.format(values.reduce(min))} y ${widget.format(values.reduce(max))}',
      child: GestureDetector(
        excludeFromSemantics: true,
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (details) => move(details.localPosition.dx),
        onHorizontalDragUpdate: (details) => move(details.localPosition.dx),
        onHorizontalDragEnd: (_) => clear(),
        onHorizontalDragCancel: clear,
        child: plot,
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.trend, this.palette, this.cursor, this.scaler);

  static const _inset = 3.0;
  final Trend trend;
  final Palette palette;
  final double? cursor;
  final TextScaler scaler;

  Color _tone(double? value) => palette.fill(trend.level(value), trend.color);

  @override
  void paint(Canvas canvas, Size size) {
    final samples = trend.samples;
    final style = trend.style;
    final bottom = size.height - _inset;
    final height = max(0.0, size.height - 2 * _inset);
    final width = max(1.0, size.width - 2 * _inset);
    if (style == TrendStyle.detail) {
      final rule = Paint()
        ..color = palette.secondary.withValues(alpha: 0.2)
        ..strokeWidth = 0.7;
      for (final fraction in const [0.0, 0.5, 1.0]) {
        final y = bottom - height * fraction;
        canvas.drawLine(Offset(0, y), Offset(size.width, y), rule);
      }
    }
    if (samples.isEmpty) return;

    final end = samples.last.time;
    final minimum = switch (style) {
      TrendStyle.detail => 30000,
      TrendStyle.sparkline => 55000,
      TrendStyle.processor => 1000,
    };
    final duration = max(minimum, end.difference(samples.first.time).inMilliseconds);
    final latest = _tone(trend.value(samples.last));

    final points = <Offset>[];
    final colors = <Color>[];
    void drawSegment() {
      if (points.length == 1) {
        canvas.drawCircle(points.single, 1.5, Paint()..color = colors.single);
      } else if (points.length > 1) {
        final line = Path()..addPolygon(points, false);
        final area = Path.from(line)
          ..lineTo(points.last.dx, bottom)
          ..lineTo(points.first.dx, bottom)
          ..close();
        Shader shade(double alpha) => ui.Gradient.linear(
          Offset.zero,
          Offset(size.width, 0),
          [for (final color in colors) color.withValues(alpha: alpha)],
          [for (final point in points) (point.dx / size.width).clamp(0.0, 1.0)],
        );
        canvas.drawPath(area, Paint()..shader = shade(style == TrendStyle.processor ? 0.24 : 0.14));
        canvas.drawPath(
          line,
          Paint()
            ..shader = shade(1)
            ..style = PaintingStyle.stroke
            ..strokeWidth = switch (style) {
              TrendStyle.detail => 2,
              TrendStyle.sparkline => 1.4,
              TrendStyle.processor => 1.15,
            }
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }
      points.clear();
      colors.clear();
    }

    DateTime? previous;
    ({Offset point, double value, DateTime time})? focus;
    Offset? tip;
    for (final sample in samples) {
      if (previous != null && sample.time.difference(previous) > const Duration(seconds: 15)) drawSegment();
      previous = sample.time;
      final value = trend.value(sample);
      tip = null;
      if (value == null) {
        drawSegment();
        continue;
      }
      final x = _inset + width * (1 - end.difference(sample.time).inMilliseconds / duration);
      final point = Offset(x, bottom - height * (value / trend.ceiling).clamp(0.0, 1.0));
      points.add(point);
      colors.add(style == TrendStyle.sparkline ? latest : _tone(value));
      tip = point;
      final cursor = this.cursor;
      // Over a gap there is nothing to read.
      final near = cursor != null && (cursor - x).abs() <= max(12, width * 7500 / duration);
      if (near && (focus == null || (cursor - x).abs() < (cursor - focus.point.dx).abs())) {
        focus = (point: point, value: value, time: sample.time);
      }
    }
    drawSegment();
    if (tip != null && style != TrendStyle.sparkline) {
      canvas.drawCircle(tip, style == TrendStyle.processor ? 1.6 : 2.5, Paint()..color = latest);
    }
    if (focus != null) _drawFocus(canvas, size, focus.point, '${clock(focus.time)} · ${trend.format(focus.value)}');
  }

  void _drawFocus(Canvas canvas, Size size, Offset point, String text) {
    canvas.drawLine(Offset(point.dx, 0), Offset(point.dx, size.height), Paint()..color = palette.secondary);
    final label = TextPainter(
      text: TextSpan(
        text: text,
        style: reading(12, color: palette.primary),
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout();
    final length = label.width + 12;
    final right = point.dx + length + 8 < size.width;
    final badge = RRect.fromRectAndRadius(
      Rect.fromLTWH(max(0, right ? point.dx + 7 : point.dx - length - 7), 0, length, label.height + 4),
      const Radius.circular(5),
    );
    canvas
      ..drawRRect(badge, Paint()..color = palette.surface)
      ..drawRRect(
        badge,
        Paint()
          ..color = palette.track
          ..style = PaintingStyle.stroke,
      );
    label.paint(canvas, Offset(badge.left + 6, 2));
    label.dispose();
  }

  // The history list is mutated in place, so a new widget always repaints.
  @override
  bool shouldRepaint(_TrendPainter old) => true;
}
