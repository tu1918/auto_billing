import 'package:flutter/material.dart';

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_edit_scope.dart';
import '../theme/theme_edit_session.dart';
import 'theme_component_controls.dart';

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
    final colors = Theme.of(context).colorScheme;
    final accent = colors.tertiary;
    return Stack(
      children: [
        content,
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _TargetBorderPainter(
                color: selected ? accent : accent.withValues(alpha: 0.45),
                width: selected ? 2 : 1.5,
                radius: context.ledgerShapes.circular(10).topLeft,
              ),
            ),
          ),
        ),
        Positioned(
          left: 6,
          top: 4,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: selected ? accent : accent.withValues(alpha: 0.18),
                borderRadius: context.ledgerShapes.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                child: Text(
                  componentKindLabels[kind] ?? kind.name,
                  style: TextStyle(
                    fontSize: context.ledgerType(10),
                    fontWeight: FontWeight.w600,
                    color: selected ? colors.onTertiary : accent,
                  ),
                ),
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
