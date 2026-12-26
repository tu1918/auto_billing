import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

import '../theme/ledger_theme.dart';
import 'ledger_backdrop.dart';

/// 路由转场时的背景层。
///
/// 背景图主题下脚手架是透明的（全局背景画在导航器下方），转场中新旧两个
/// 路由同时绘制，新页面透明处会直接透出旧页面的内容；卡片里的
/// [BackdropFilter] 还会把旧页面一起糊进来。动画结束、旧路由停止绘制的那一帧，
/// 这些残影就“突变消失”。所以新路由在转场期间必须自带一份不透明的背景：
///
/// - 内层是 Cupertino 水平滑入（iOS / macOS）时，背景副本按滑入位移反向抵消
///   并由路由自身边界裁剪：背景图全程停在原地，只有页面内容滑进滑出；
/// - 其他转场（Android 预测返回、Zoom 等）没有可抵消的纯位移，就让整页连同
///   背景副本一起动。
///
/// 静止态不画副本，交给 app 层的全局背景（下拉刷新、背景编辑实时预览都靠它），
/// 转场结束后两边的像素完全一致，所以不会出现跳变。
final class LedgerBackdropPageTransitionsBuilder
    extends PageTransitionsBuilder {
  const LedgerBackdropPageTransitionsBuilder(
    this.inner, {
    this.stationaryBackdrop = false,
  });

  final PageTransitionsBuilder inner;

  /// 内层是否是可以抵消位移的水平滑入转场（Cupertino）。
  final bool stationaryBackdrop;

  @override
  Duration get transitionDuration => inner.transitionDuration;

  @override
  Duration get reverseTransitionDuration => inner.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      inner.delegatedTransition;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 没有背景图时不改现有转场，页面自身就是不透明的。
    if (!context.ledgerMotif.hasImage) {
      return inner.buildTransitions(
        route,
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    final wrapped = stationaryBackdrop && !route.fullscreenDialog
        ? _StationaryBackdropTransition(
            route: route,
            animation: animation,
            child: child,
          )
        : _PageBackdropTransition(animation: animation, child: child);
    return inner.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      wrapped,
    );
  }
}

/// 背景图主题的页面转场表。
PageTransitionsTheme ledgerPageTransitionsTheme({required bool cupertino}) {
  const slide = LedgerBackdropPageTransitionsBuilder(
    CupertinoPageTransitionsBuilder(),
    stationaryBackdrop: true,
  );
  if (cupertino) {
    return const PageTransitionsTheme(
      builders: {TargetPlatform.android: slide, TargetPlatform.iOS: slide},
    );
  }
  return const PageTransitionsTheme(
    builders: {
      // Flutter 3.50 的 Android 默认转场会在新旧路由之间铺一层
      // surface 色。透明后仍保留预测返回，同时让全局背景持续可见。
      TargetPlatform.android: LedgerBackdropPageTransitionsBuilder(
        PredictiveBackPageTransitionsBuilder(fallbackColor: Colors.transparent),
      ),
      TargetPlatform.iOS: slide,
      TargetPlatform.macOS: slide,
      TargetPlatform.windows: LedgerBackdropPageTransitionsBuilder(
        ZoomPageTransitionsBuilder(backgroundColor: Colors.transparent),
      ),
      TargetPlatform.linux: LedgerBackdropPageTransitionsBuilder(
        ZoomPageTransitionsBuilder(backgroundColor: Colors.transparent),
      ),
    },
  );
}

/// 路由自己的动画在跑时才需要背景副本；静止态透明，露出 app 层全局背景。
bool _inTransition(Animation<double> animation) =>
    animation.status == AnimationStatus.forward ||
    animation.status == AnimationStatus.reverse;

/// 始终保留同一个子树结构：背景层靠 `Offstage` 开关，页面内容不换位置，
/// 避免转场结束时页面 State 被重建。
Widget _pageWithBackdrop({
  required bool visible,
  required Widget child,
  Offset? counterTranslation,
}) {
  Widget backdrop = const LedgerBackdrop(child: SizedBox.expand());
  if (counterTranslation != null) {
    backdrop = ClipRect(
      child: FractionalTranslation(
        translation: counterTranslation,
        child: backdrop,
      ),
    );
  }
  return Stack(
    fit: StackFit.expand,
    children: [
      Positioned.fill(
        child: IgnorePointer(
          child: Offstage(offstage: !visible, child: backdrop),
        ),
      ),
      child,
    ],
  );
}

/// 整页（含背景副本）跟着转场一起动；用于没有纯水平位移的转场。
final class _PageBackdropTransition extends StatelessWidget {
  const _PageBackdropTransition({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) =>
          _pageWithBackdrop(visible: _inTransition(animation), child: child!),
    );
  }
}

/// Cupertino 水平滑入：背景副本反向抵消滑入位移，背景图停在原地。
///
/// 位移公式与 [CupertinoPageTransition] 的主路由位移保持一致：
/// `_kRightMiddleTween`（1 → 0）配合 `Curves.fastEaseInToSlowEaseOut`，
/// 返回手势拖动期间改为线性跟手。
final class _StationaryBackdropTransition extends StatefulWidget {
  const _StationaryBackdropTransition({
    required this.route,
    required this.animation,
    required this.child,
  });

  final PageRoute<dynamic> route;
  final Animation<double> animation;
  final Widget child;

  @override
  State<_StationaryBackdropTransition> createState() =>
      _StationaryBackdropTransitionState();
}

class _StationaryBackdropTransitionState
    extends State<_StationaryBackdropTransition> {
  CurvedAnimation? _curve;

  @override
  void initState() {
    super.initState();
    _setupCurve();
  }

  @override
  void didUpdateWidget(covariant _StationaryBackdropTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation ||
        oldWidget.route != widget.route) {
      _disposeCurve();
      _setupCurve();
    }
  }

  @override
  void dispose() {
    _disposeCurve();
    super.dispose();
  }

  void _disposeCurve() {
    _curve?.dispose();
    _curve = null;
  }

  void _setupCurve() {
    if (widget.route.popGestureInProgress) return;
    _curve = CurvedAnimation(
      parent: widget.animation,
      curve: Curves.fastEaseInToSlowEaseOut,
      reverseCurve: Curves.fastEaseInToSlowEaseOut.flipped,
    );
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context) == TextDirection.rtl
        ? -1.0
        : 1.0;
    return AnimatedBuilder(
      animation: widget.animation,
      child: widget.child,
      builder: (context, child) {
        final progress = widget.route.popGestureInProgress
            ? widget.animation.value
            : _curve?.value ?? widget.animation.value;
        // 路由自身被父级平移的分数（页面宽度的比例），取反向抵消。
        final slide = direction * (1 - progress);
        return _pageWithBackdrop(
          visible: _inTransition(widget.animation),
          counterTranslation: Offset(-slide, 0),
          child: child!,
        );
      },
    );
  }
}
