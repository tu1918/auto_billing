import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/money.dart';
import '../../domain/rules/report.dart';
import '../theme/ledger_theme.dart';

/// 报表里的收入 / 支出双折线图。不依赖第三方图表库，保持离线包体稳定。
final class ReportTrendLineChart extends StatelessWidget {
  const ReportTrendLineChart({super.key, required this.points});

  final List<ReportTrendPoint> points;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 190,
      width: double.infinity,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _TrendLinePainter(
            points: points,
            incomeColor: theme.colorScheme.primary,
            expenseColor: theme.colorScheme.error,
            gridColor: theme.colorScheme.outlineVariant.withValues(alpha: 0.55),
            labelColor: theme.colorScheme.onSurfaceVariant,
            labelStyle: theme.textTheme.labelSmall ?? const TextStyle(),
          ),
        ),
      ),
    );
  }
}

/// 饼图的一项。类目与账户共用同一套交互和绘制规则。
final class ReportPieDatum {
  const ReportPieDatum({required this.label, required this.cents});

  final String label;
  final int cents;
}

/// 可点击扇区或标签的占比饼图。选中项会沿扇区中线向外升起。
final class ReportPieChart extends StatelessWidget {
  const ReportPieChart({
    super.key,
    required this.keyPrefix,
    required this.data,
    required this.onSelected,
    this.selectedIndex,
  });

  final String keyPrefix;
  final List<ReportPieDatum> data;
  final int? selectedIndex;
  final ValueChanged<int> onSelected;

  int get _totalCents => data.fold(0, (sum, item) => sum + item.cents);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final palette = _palette(colors);
    final selected =
        selectedIndex != null && selectedIndex! < data.length
        ? selectedIndex
        : null;
    final total = _totalCents;
    return LayoutBuilder(
      builder: (context, constraints) {
        final dimension = math.min(constraints.maxWidth, 194.0);
        final chart = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: total <= 0
              ? null
              : (details) {
                  final index = _hitTest(
                    details.localPosition,
                    dimension,
                    data,
                    total,
                  );
                  if (index != null) onSelected(index);
                },
          child: SizedBox.square(
            dimension: dimension,
            child: CustomPaint(
              painter: _PiePainter(
                data: data,
                totalCents: total,
                colors: palette,
                selectedIndex: selected,
                outlineColor: colors.surface.withValues(alpha: 0.9),
              ),
            ),
          ),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: chart),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (var index = 0; index < data.length; index++)
                  _LegendItem(
                    key: ValueKey('$keyPrefix-label-$index'),
                    label: data[index].label,
                    percent: total <= 0 ? 0 : data[index].cents / total,
                    color: palette[index % palette.length],
                    selected: selected == index,
                    onTap: () => onSelected(index),
                  ),
              ],
            ),
            if (selected != null) ...[
              const SizedBox(height: 10),
              AnimatedContainer(
                key: ValueKey('$keyPrefix-selection'),
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius: context.ledgerShapes.smallRadius,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: palette[selected % palette.length],
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        data[selected].label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                    Text(
                      '${_percent(data[selected].cents, total)} · '
                      '¥ ${Money(data[selected].cents)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

final class _LegendItem extends StatelessWidget {
  const _LegendItem({
    super.key,
    required this.label,
    required this.percent,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final double percent;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      label: '$label ${(percent * 100).toStringAsFixed(1)}%',
      child: Material(
        color: selected ? colors.surfaceContainerHigh : Colors.transparent,
        shape: const StadiumBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 176),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '${(percent * 100).toStringAsFixed(1)}%',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

final class _TrendLinePainter extends CustomPainter {
  const _TrendLinePainter({
    required this.points,
    required this.incomeColor,
    required this.expenseColor,
    required this.gridColor,
    required this.labelColor,
    required this.labelStyle,
  });

  final List<ReportTrendPoint> points;
  final Color incomeColor;
  final Color expenseColor;
  final Color gridColor;
  final Color labelColor;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    const left = 8.0;
    const right = 8.0;
    const top = 12.0;
    const bottom = 32.0;
    final plot = Rect.fromLTRB(left, top, size.width - right, size.height - bottom);
    final peak = points.fold<int>(
      1,
      (max, point) =>
          math.max(max, math.max(point.incomeCents, point.expenseCents)),
    );
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = plot.top + plot.height * i / 3;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
    }

    final income = _pointsFor(
      plot,
      (point) => point.incomeCents,
      peak,
    );
    final expense = _pointsFor(
      plot,
      (point) => point.expenseCents,
      peak,
    );
    _drawArea(canvas, plot, income, incomeColor);
    _drawArea(canvas, plot, expense, expenseColor);
    _drawLine(canvas, income, incomeColor);
    _drawLine(canvas, expense, expenseColor);
    _drawDots(canvas, income, incomeColor);
    _drawDots(canvas, expense, expenseColor);
    _drawLabels(canvas, plot);
  }

  List<Offset> _pointsFor(
    Rect plot,
    int Function(ReportTrendPoint point) valueOf,
    int peak,
  ) {
    return [
      for (var index = 0; index < points.length; index++)
        Offset(
          points.length == 1
              ? plot.center.dx
              : plot.left + plot.width * index / (points.length - 1),
          plot.bottom - plot.height * valueOf(points[index]) / peak,
        ),
    ];
  }

  void _drawArea(Canvas canvas, Rect plot, List<Offset> points, Color color) {
    if (points.length < 2) return;
    final path = Path()..moveTo(points.first.dx, plot.bottom);
    for (final point in points) {
      path.lineTo(point.dx, point.dy);
    }
    path
      ..lineTo(points.last.dx, plot.bottom)
      ..close();
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: 0.18), color.withValues(alpha: 0)],
      ).createShader(plot);
    canvas.drawPath(path, paint);
  }

  void _drawLine(Canvas canvas, List<Offset> points, Color color) {
    if (points.length < 2) return;
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, paint);
  }

  void _drawDots(Canvas canvas, List<Offset> points, Color color) {
    final fill = Paint()..color = color;
    for (final point in points) {
      canvas.drawCircle(point, 3.2, fill);
    }
  }

  void _drawLabels(Canvas canvas, Rect plot) {
    for (var index = 0; index < points.length; index++) {
      final x = points.length == 1
          ? plot.center.dx
          : plot.left + plot.width * index / (points.length - 1);
      final painter = TextPainter(
        text: TextSpan(
          text: _tickLabel(points[index].period),
          style: labelStyle.copyWith(color: labelColor),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      painter.paint(
        canvas,
        Offset(x - painter.width / 2, plot.bottom + 10),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TrendLinePainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.incomeColor != incomeColor ||
      oldDelegate.expenseColor != expenseColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.labelColor != labelColor ||
      oldDelegate.labelStyle != labelStyle;
}

final class _PiePainter extends CustomPainter {
  const _PiePainter({
    required this.data,
    required this.totalCents,
    required this.colors,
    required this.selectedIndex,
    required this.outlineColor,
  });

  final List<ReportPieDatum> data;
  final int totalCents;
  final List<Color> colors;
  final int? selectedIndex;
  final Color outlineColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty || totalCents <= 0) return;
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) / 2 - 12;
    final rect = Rect.fromCircle(center: center, radius: radius);
    const startAngle = -math.pi / 2;
    const gap = 0.018;
    var angle = startAngle;
    for (var index = 0; index < data.length; index++) {
      final sweep = math.pi * 2 * data[index].cents / totalCents;
      final middle = angle + sweep / 2;
      final selected = index == selectedIndex;
      final offset = selected
          ? Offset(math.cos(middle), math.sin(middle)) * 9
          : Offset.zero;
      final sliceRect = rect.shift(offset);
      final paint = Paint()
        ..color = colors[index % colors.length]
        ..style = PaintingStyle.fill;
      final visibleSweep = data.length == 1
          ? sweep
          : math.max(0.0, sweep - gap);
      canvas.drawArc(sliceRect, angle + gap / 2, visibleSweep, true, paint);
      if (selected) {
        canvas.drawArc(
          sliceRect,
          angle + gap / 2,
          visibleSweep,
          true,
          Paint()
            ..color = outlineColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5,
        );
      }
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _PiePainter oldDelegate) =>
      oldDelegate.data != data ||
      oldDelegate.totalCents != totalCents ||
      oldDelegate.colors != colors ||
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.outlineColor != outlineColor;
}

int? _hitTest(
  Offset position,
  double dimension,
  List<ReportPieDatum> data,
  int total,
) {
  final center = Offset(dimension / 2, dimension / 2);
  final delta = position - center;
  if (delta.distance > dimension / 2) return null;
  final angle = (math.atan2(delta.dy, delta.dx) + math.pi / 2) %
      (math.pi * 2);
  var cursor = 0.0;
  for (var index = 0; index < data.length; index++) {
    cursor += math.pi * 2 * data[index].cents / total;
    if (angle <= cursor) return index;
  }
  return data.length - 1;
}

List<Color> _palette(ColorScheme colors) {
  final baseHue = HSLColor.fromColor(colors.primary).hue;
  return [
    colors.primary,
    colors.tertiary,
    HSLColor.fromAHSL(1, (baseHue + 52) % 360, 0.52, 0.58).toColor(),
    HSLColor.fromAHSL(1, (baseHue + 118) % 360, 0.48, 0.56).toColor(),
    HSLColor.fromAHSL(1, (baseHue + 184) % 360, 0.52, 0.55).toColor(),
    HSLColor.fromAHSL(1, (baseHue + 246) % 360, 0.46, 0.59).toColor(),
  ];
}

String _percent(int cents, int total) =>
    '${(total <= 0 ? 0 : cents / total * 100).toStringAsFixed(1)}%';

String _tickLabel(ReportPeriod period) {
  final start = period.start;
  return switch (period.unit) {
    ReportPeriodUnit.day => '${start.month}/${start.day}',
    ReportPeriodUnit.week => '${start.month}/${start.day}',
    ReportPeriodUnit.month => '${start.month}月',
    ReportPeriodUnit.quarter => 'Q${((start.month - 1) ~/ 3) + 1}',
    ReportPeriodUnit.year => '${start.year}',
  };
}
