import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HapticFeedback;

import '../../domain/theme/theme_tokens.dart';
import '../theme/ledger_theme.dart';
import '../theme/theme_customize_scope.dart';
import '../theme/theme_edit_scope.dart';
import '../theme/theme_edit_session.dart';

/// 可编辑组件的基类：统一提供「长按进入外观编辑」的行为。
///
/// 子类只实现 [buildContent]；基类负责长按命中、编辑态冻结内容、
/// 选中描边与滚动到托盘上方。嵌套的可编辑组件不重复注册行为，
/// 由最外层组件代表整块视觉单元。
abstract class EditableComponent extends StatefulWidget {
  const EditableComponent({super.key, required this.kind});

  final ThemeComponentKind kind;

  /// 组件的实际内容；基类会在它外面套长按 / 编辑态容器。
  Widget buildContent(BuildContext context);

  @override
  State<EditableComponent> createState() => _EditableComponentState();
}

class _EditableComponentState extends State<EditableComponent> {
  @override
  Widget build(BuildContext context) {
    final session = ThemeEditScope.maybeOf(context);
    if (_InsideTarget.maybeOf(context) != null) {
      // 内层目标由外层代表，只渲染内容，避免重复描边和重复命中。
      return widget.buildContent(context);
    }
    final editing = session != null;
    final selected = session?.selected == widget.kind;
    final customize = editing ? null : ThemeCustomizeScope.maybeOf(context);
    final content = widget.buildContent(context);

    Widget framed = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: editing || customize != null
          ? () => _handleLongPress(context, session)
          : null,
      onTap: session == null ? null : () => _select(context, session),
      child: editing ? AbsorbPointer(absorbing: true, child: content) : content,
    );
    // 嵌套目标始终由最外层视觉单元接管命中；否则普通态长按外层卡片时，
    // 内层列表项会抢走手势并进入错误的组件编辑。
    framed = _InsideTarget(child: framed);
    // 取景预览时页面就是最终效果，不叠编辑用的选中描边。
    if (!selected || (session?.isPreviewing ?? false)) return framed;

    final colors = Theme.of(context).colorScheme;
    return Stack(
      children: [
        framed,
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

  void _handleLongPress(BuildContext context, ThemeEditSession? session) {
    if (session != null) {
      _select(context, session);
      return;
    }
    final customize = ThemeCustomizeScope.maybeOf(context);
    if (customize == null) return;
    customize.onStart(widget.kind, context);
  }

  void _select(BuildContext context, ThemeEditSession session) {
    HapticFeedback.selectionClick();
    session.select(widget.kind, anchor: context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(session.revealSelection());
    });
  }
}

/// 通用包装：把任意内容登记成 [kind] 类可编辑组件。
final class ThemeEditTarget extends EditableComponent {
  const ThemeEditTarget({super.key, required super.kind, required this.child});

  final Widget child;

  @override
  Widget buildContent(BuildContext context) => child;
}

/// 页面空白处的长按入口：正常态长按进入编辑并选中页面背景，
/// 编辑态长按 / 点按回到页面背景配置。
final class ThemeEditBackground extends StatelessWidget {
  const ThemeEditBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final session = ThemeEditScope.maybeOf(context);
    final customize = ThemeCustomizeScope.maybeOf(context);
    if (session == null && customize == null) return child;

    void start() {
      if (session != null) {
        HapticFeedback.selectionClick();
        session.select(null);
        return;
      }
      customize!.onStart(null, context);
    }

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: start,
      onTap: session == null ? null : () => session.select(null),
      child: child,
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
