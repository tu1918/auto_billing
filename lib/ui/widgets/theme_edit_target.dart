import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_scope.dart';
import '../theme/theme_edit_session.dart';
import 'theme_edit_jiggle.dart';

/// 编辑态里的一块可点区域。只在有 [ThemeEditScope] 时生效；
/// 平时原样返回 child，不增加布局层。
///
/// 目标不嵌套出多个标签：外层目标负责轮廓与命中，内层目标只负责样式，
/// 这样账户行、流水行这类“卡片 + 行”的视觉单元只出现一次。
///
/// 预览态里页面被整体冻结，点击由预览层统一命中；
/// 外层目标在这里登记自己的矩形，供 [ThemeEditSession.targetAt] 使用。
final class ThemeEditTarget extends StatefulWidget {
  const ThemeEditTarget({super.key, required this.kind, required this.child});

  final ThemeComponentKind kind;
  final Widget child;

  @override
  State<ThemeEditTarget> createState() => _ThemeEditTargetState();
}

class _ThemeEditTargetState extends State<ThemeEditTarget> {
  ThemeEditSession? _registered;
  ThemeComponentKind? _registeredKind;

  @override
  void dispose() {
    _registered?.unregisterTarget(context);
    super.dispose();
  }

  void _syncRegistration(ThemeEditSession? session, {required bool nested}) {
    if (session == null || nested) {
      if (_registered != null) {
        _registered!.unregisterTarget(context);
        _registered = null;
        _registeredKind = null;
      }
      return;
    }
    if (identical(_registered, session) && _registeredKind == widget.kind) {
      return;
    }
    _registered?.unregisterTarget(context);
    _registered = session;
    _registeredKind = widget.kind;
    session.registerTarget(widget.kind, context);
  }

  @override
  Widget build(BuildContext context) {
    final session = ThemeEditScope.maybeOf(context);
    if (session == null) {
      _syncRegistration(null, nested: false);
      return widget.child;
    }
    final nested = _InsideTarget.maybeOf(context) != null;
    _syncRegistration(session, nested: nested);
    final content = _InsideTarget(child: widget.child);
    if (nested) return content;
    final kind = widget.kind;
    final selected = session.selected == kind;
    if (!selected) {
      // 未选中：随共享控制器轻微抖动（iOS 图标风格），不画描边与角标。
      final jiggle = ThemeEditJiggle.maybeOf(context);
      if (jiggle != null) {
        final phase = kind.index * 0.9;
        return AnimatedBuilder(
          animation: jiggle.controller,
          builder: (context, child) => Transform.rotate(
            angle:
                math.sin(jiggle.controller.value * 2 * math.pi + phase) * 0.02,
            child: child,
          ),
          child: content,
        );
      }
      return content;
    }
    // 选中：强调色描边标出编辑范围。
    final colors = Theme.of(context).colorScheme;
    return Stack(
      children: [
        content,
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _TargetBorderPainter(
                color: colors.tertiary,
                width: 2,
                radius: context.ledgerShapes.circular(10).topLeft,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

final class _InsideTarget extends InheritedWidget {
  const _InsideTarget({required super.child});

  static _InsideTarget? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_InsideTarget>();

  @override
  bool updateShouldNotify(_InsideTarget oldWidget) => false;
}

final class _TargetBorderPainter extends CustomPainter {
  const _TargetBorderPainter({
    required this.color,
    required this.width,
    required this.radius,
  });

  final Color color;
  final double width;
  final Radius radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color;
    final rect = Rect.fromLTWH(
      width / 2,
      width / 2,
      size.width - width,
      size.height - width,
    );
    canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), paint);
  }

  @override
  bool shouldRepaint(_TargetBorderPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.width != width ||
      oldDelegate.radius != radius;
}
