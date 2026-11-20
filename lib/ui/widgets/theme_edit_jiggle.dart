import 'package:flutter/material.dart';

/// 编辑态共享的抖动动画：控制器由预览层持有，所有可编辑目标
/// 用同一个相位基准旋转，避免每块目标各开一个 ticker。
final class ThemeEditJiggle extends InheritedWidget {
  const ThemeEditJiggle({
    super.key,
    required this.controller,
    required super.child,
  });

  final AnimationController controller;

  static ThemeEditJiggle? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeEditJiggle>();

  @override
  bool updateShouldNotify(ThemeEditJiggle oldWidget) => false;
}
