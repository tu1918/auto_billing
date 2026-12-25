import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../domain/model/tray_page.dart';

/// 底部托盘页签的图标 + 文字。
///
/// 文字和图标放在同一颗 `icon` 里，是因为托盘收起后库只绘制选中页签的
/// `activeIcon`，不画 `GlassTab.label`；把文字放进图标里，收起成居中短托盘时
/// 文字也能一起保留。
///
/// 收入 / 分配 / 债务往来三枚图标有激活过程：`progress` 从 0 到 1 时分别
/// 画出上涨曲线、把圆分两笔划分、两只手合拢握手。未激活时传固定的 1，
/// 显示完整轮廓。
class TrayTabIcon extends StatelessWidget {
  const TrayTabIcon({
    super.key,
    required this.page,
    required this.label,
    required this.iconData,
    required this.labelStyle,
    this.progress = const AlwaysStoppedAnimation<double>(1),
  });

  final TrayPage page;
  final String label;
  final IconData iconData;
  final TextStyle? labelStyle;
  final Animation<double> progress;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final color = iconTheme.color ?? Theme.of(context).colorScheme.onSurface;
    final size = iconTheme.size ?? 24;
    final style = (labelStyle ?? const TextStyle()).copyWith(color: color);

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: size,
            height: size,
            child: switch (page) {
              TrayPage.income => AnimatedBuilder(
                animation: progress,
                builder: (context, _) => CustomPaint(
                  painter: _IncomeTrayPainter(
                    color: color,
                    progress: progress.value,
                  ),
                ),
              ),
              TrayPage.allocation => AnimatedBuilder(
                animation: progress,
                builder: (context, _) => CustomPaint(
                  painter: _AllocationTrayPainter(
                    color: color,
                    progress: progress.value,
                  ),
                ),
              ),
              TrayPage.debts => AnimatedBuilder(
                animation: progress,
                builder: (context, _) => _DebtsHandshakeIcon(
                  color: color,
                  size: size,
                  progress: progress.value,
                ),
              ),
              _ => Icon(iconData, size: size, color: color),
            },
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.center,
            overflow: TextOverflow.clip,
            style: style,
          ),
        ],
      ),
    );
  }
}

double _eased(double progress) =>
    Curves.easeInOutCubic.transform(progress.clamp(0.0, 1.0));

Paint _strokePainter(Color color, {double width = 1.8}) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

/// 收入：一条慢慢往上画出来的上涨曲线，末尾收出箭头。
class _IncomeTrayPainter extends CustomPainter {
  const _IncomeTrayPainter({required this.color, required this.progress});

  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24.0;
    canvas.save();
    canvas.scale(scale);

    final paint = _strokePainter(color);
    final t = _eased(progress);
    final points = const [
      Offset(3.0, 17.2),
      Offset(8.8, 11.4),
      Offset(12.8, 14.8),
      Offset(20.2, 6.4),
    ];
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }

    final lineT = (t / 0.8).clamp(0.0, 1.0);
    if (lineT > 0) {
      final metric = path.computeMetrics().first;
      canvas.drawPath(metric.extractPath(0, metric.length * lineT), paint);
    }

    final arrowT = ((t - 0.72) / 0.28).clamp(0.0, 1.0);
    if (arrowT > 0) {
      final end = points.last;
      canvas.drawLine(Offset(end.dx - 4.8 * arrowT, end.dy), end, paint);
      canvas.drawLine(end, Offset(end.dx, end.dy + 4.8 * arrowT), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _IncomeTrayPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.progress != progress;
}

/// 分配：先画出整圆，再分两笔把圆划开（两条半径把一个圆分成几份）。
class _AllocationTrayPainter extends CustomPainter {
  const _AllocationTrayPainter({required this.color, required this.progress});

  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24.0;
    canvas.save();
    canvas.scale(scale);

    final paint = _strokePainter(color);
    final t = _eased(progress);
    const center = Offset(12, 12);
    const radius = 8.2;

    final circleT = (t / 0.42).clamp(0.0, 1.0);
    if (circleT > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        math.pi * 2 * circleT,
        false,
        paint,
      );
    }

    final firstT = ((t - 0.36) / 0.28).clamp(0.0, 1.0);
    if (firstT > 0) {
      canvas.drawLine(center, center.translate(0, -radius * firstT), paint);
    }

    final secondT = ((t - 0.64) / 0.36).clamp(0.0, 1.0);
    if (secondT > 0) {
      final direction = Offset(math.cos(math.pi / 6), math.sin(math.pi / 6));
      canvas.drawLine(center, center + direction * radius * secondT, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AllocationTrayPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.progress != progress;
}

/// 债务往来：两只手从两侧慢慢合拢，随后收成握手图标。
class _DebtsHandshakeIcon extends StatelessWidget {
  const _DebtsHandshakeIcon({
    required this.color,
    required this.size,
    required this.progress,
  });

  final Color color;
  final double size;
  final double progress;

  @override
  Widget build(BuildContext context) {
    final t = _eased(progress);
    final approach = Curves.easeOutCubic.transform((t / 0.68).clamp(0.0, 1.0));
    final meet = ((t - 0.62) / 0.38).clamp(0.0, 1.0);
    final offset = size * 0.34 * (1 - approach);
    final handSize = size * 0.54;
    // 两只手先合拢，再收成握手图标：手先淡出，握手图标随后淡入，
    // 中间只留很短的交叠，避免两层图形糊在一起。
    final handOpacity = 1 - ((t - 0.55) / 0.15).clamp(0.0, 1.0);

    Widget hand({required double angle, required double dx}) => Opacity(
      opacity: handOpacity,
      child: Transform.translate(
        offset: Offset(dx, 0),
        child: Transform.rotate(
          angle: angle,
          child: Icon(Icons.back_hand_outlined, size: handSize, color: color),
        ),
      ),
    );

    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.hardEdge,
      children: [
        hand(angle: math.pi / 2, dx: -offset),
        hand(angle: -math.pi / 2, dx: offset),
        Opacity(
          opacity: meet,
          child: Transform.scale(
            scale: 0.78 + 0.22 * meet,
            child: Icon(Icons.handshake_outlined, size: size, color: color),
          ),
        ),
      ],
    );
  }
}
