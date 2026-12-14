import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// 卡片堆叠的滑出语义：左 = 否定（删除），右 = 肯定（入账）。
enum StackSwipeAction { left, right }

/// 卡片堆叠的外部触发器：底部按钮与手势走同一条动画管线。
///
/// 同时暴露 [busy]，让按钮在飞出 / 回弹期间显示禁用态。
final class SwipeCardStackController extends ChangeNotifier {
  _SwipeCardStackState? _state;
  bool _busy = false;

  bool get busy => _busy;

  /// 以程序方式触发一次滑出（等价于一次高速手势）。
  Future<void> trigger(StackSwipeAction action) async {
    final state = _state;
    if (state == null || _busy || !state.mounted) return;
    await state.triggerAction(action);
  }

  void _setBusy(bool value) {
    if (_busy == value) return;
    _busy = value;
    notifyListeners();
  }
}

enum _StackPhase { idle, dragging, holding, flying, settling }

/// 可拖拽的卡片堆叠：当前卡在最前，后续卡片依次从它的上方露出顶边；
/// 顶部卡片跟随横向位移平移 + 旋转倾斜，下一张随之向上、放大补位。
/// 松手时横向速度超过 [velocityThreshold] 就沿手势方向飞出并回调移除，
/// 没到阈值则用欠阻尼弹簧弹回原位。
///
/// 每张卡片都由 [cardBuilder] 按真实内容渲染，最多同时显示 [maxVisible] 张。
final class SwipeCardStack extends StatefulWidget {
  const SwipeCardStack({
    super.key,
    required this.itemCount,
    required this.cardBuilder,
    required this.onAction,
    required this.onActionDone,
    this.controller,
    this.maxVisible = 3,
    this.velocityThreshold = 600,
    this.maxRotation = 0.18,
    this.stackStep = 26.0,
    this.stackDepthStep = 9.0,
    this.stackScaleStep = 0.05,
    this.flyDuration = const Duration(milliseconds: 320),
  });

  final int itemCount;

  /// 按索引渲染卡片；索引 0 是顶卡。非顶卡会被自动 IgnorePointer。
  final Widget Function(BuildContext context, int index) cardBuilder;

  /// 滑出 / 按钮触发后先询问业务是否成立（写库、校验等）。
  /// 返回 false 时卡片弹簧回弹，不移除。
  final Future<bool> Function(int index, StackSwipeAction action) onAction;

  /// 飞出动画结束后调用，由外部把该索引的条目移除。
  final void Function(int index, StackSwipeAction action) onActionDone;

  final SwipeCardStackController? controller;

  /// 最多渲染几张卡片（含顶卡）。
  final int maxVisible;

  /// 松手横向速度阈值（px/s），超过才飞出。
  final double velocityThreshold;

  /// 顶卡满偏旋转角（弧度）。
  final double maxRotation;

  /// 第二张相对当前卡上移的距离，也就是它露出的顶边高度。
  final double stackStep;

  /// 第三张起每深一层额外上移的距离，只留下一点顶部轮廓。
  final double stackDepthStep;

  /// 每深一层缩小的比例（0.05 => 下一张 0.95）。
  final double stackScaleStep;

  final Duration flyDuration;

  @override
  State<SwipeCardStack> createState() => _SwipeCardStackState();
}

class _SwipeCardStackState extends State<SwipeCardStack>
    with TickerProviderStateMixin {
  late final AnimationController _fly = AnimationController(
    vsync: this,
    duration: widget.flyDuration,
  );
  // 值域放宽：弹簧回弹需要过冲（value > 1 表示越过原位摆向另一侧），
  // 默认 [0, 1] 会被 animateWith 钳制掉回弹的余震。
  late final AnimationController _settle = AnimationController(
    vsync: this,
    lowerBound: -1,
    upperBound: 2,
  );

  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 420,
    damping: 24,
  );

  _StackPhase _phase = _StackPhase.idle;
  double _width = 0;
  double _dragDx = 0;
  double _releaseDx = 0;
  double _releaseT = 0;
  double _flyFrom = 0;
  double _flyTo = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _fly.addListener(_tick);
    _settle.addListener(_tick);
    _settle.addStatusListener(_onSettleStatus);
    widget.controller?._state = this;
  }

  @override
  void didUpdateWidget(SwipeCardStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._state = null;
      widget.controller?._state = this;
    }
  }

  @override
  void dispose() {
    widget.controller?._state = null;
    _fly.dispose();
    _settle.dispose();
    super.dispose();
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  void _onSettleStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    setState(() {
      _phase = _StackPhase.idle;
      _dragDx = 0;
      _releaseDx = 0;
      _releaseT = 0;
    });
  }

  double _currentDx() => switch (_phase) {
    _StackPhase.idle => 0,
    _StackPhase.dragging => _dragDx,
    _StackPhase.holding => _releaseDx,
    _StackPhase.flying => _flyFrom + (_flyTo - _flyFrom) * _fly.value,
    _StackPhase.settling => _releaseDx * (1 - _settle.value),
  };

  double _tFor(double dx) =>
      _width <= 0 ? 0 : (dx.abs() / (_width * 0.5)).clamp(0.0, 1.0);

  double get _progress => switch (_phase) {
    _StackPhase.idle => 0,
    _StackPhase.dragging => _tFor(_dragDx),
    _StackPhase.holding => _releaseT,
    _StackPhase.flying => math.max(_releaseT, _fly.value),
    _StackPhase.settling => (_releaseT * (1 - _settle.value)).clamp(0.0, 1.0),
  };

  double _rotationFor(double dx) {
    if (_width <= 0) return 0;
    final ratio = (dx / (_width * 0.5)).clamp(-1.4, 1.4);
    return widget.maxRotation * ratio;
  }

  void _onDragStart(DragStartDetails details) {
    if (_busy || widget.itemCount == 0) return;
    _fly.stop();
    _settle.stop();
    setState(() {
      _phase = _StackPhase.dragging;
      _dragDx = 0;
    });
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (_phase != _StackPhase.dragging) return;
    setState(() => _dragDx += details.delta.dx);
  }

  Future<void> _onDragEnd(DragEndDetails details) async {
    if (_phase != _StackPhase.dragging) return;
    final vx = details.velocity.pixelsPerSecond.dx;
    if (vx.abs() >= widget.velocityThreshold) {
      await _runAction(
        vx < 0 ? StackSwipeAction.left : StackSwipeAction.right,
        vx,
      );
    } else {
      _springBack(vx);
    }
  }

  Future<void> triggerAction(StackSwipeAction action) =>
      _runAction(action, action == StackSwipeAction.left ? -1200.0 : 1200.0);

  Future<void> _runAction(StackSwipeAction action, double vx) async {
    if (_busy || widget.itemCount == 0) return;
    if (_phase == _StackPhase.flying || _phase == _StackPhase.holding) return;
    _busy = true;
    widget.controller?._setBusy(true);
    setState(() {
      _releaseDx = _currentDx();
      _releaseT = _tFor(_releaseDx);
      _phase = _StackPhase.holding;
    });

    final ok = await widget.onAction(0, action);
    if (!mounted) return;
    if (!ok) {
      _busy = false;
      widget.controller?._setBusy(false);
      _springBack(vx);
      return;
    }

    final direction = action == StackSwipeAction.left ? -1.0 : 1.0;
    setState(() {
      _flyFrom = _releaseDx;
      _flyTo = direction * math.max(_width * 1.5, _releaseDx.abs() + _width);
      _phase = _StackPhase.flying;
    });
    await _fly.forward(from: 0);
    if (!mounted) return;
    widget.onActionDone(0, action);
    _fly.reset();
    setState(() {
      _phase = _StackPhase.idle;
      _dragDx = 0;
      _releaseDx = 0;
      _releaseT = 0;
    });
    _busy = false;
    widget.controller?._setBusy(false);
  }

  void _springBack(double vx) {
    final startDx = _currentDx();
    _releaseT = _tFor(startDx);
    if (startDx.abs() < 0.5) {
      setState(() {
        _phase = _StackPhase.idle;
        _dragDx = 0;
        _releaseDx = 0;
        _releaseT = 0;
      });
      return;
    }
    // 速度投影到「回弹进度」上，保持松手瞬间的运动连续性：先顺着惯性
    // 再出去一点，再被弹簧拉回并轻微过冲。
    final startVelocity = (-vx / startDx).clamp(-40.0, 40.0);
    setState(() {
      _releaseDx = startDx;
      _phase = _StackPhase.settling;
    });
    _settle.animateWith(SpringSimulation(_spring, 0, 1, startVelocity));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.maxWidth;
        final visible = math.min(widget.maxVisible, widget.itemCount);
        final dx = _currentDx();
        final progress = _progress;
        final flyOpacity = _phase == _StackPhase.flying
            ? 1 - ((_fly.value - 0.45) / 0.55).clamp(0.0, 1.0)
            : 1.0;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (var index = visible - 1; index >= 1; index--)
              Positioned.fill(
                child: IgnorePointer(
                  child: Builder(
                    builder: (context) {
                      final pos = (index - progress).clamp(
                        0.0,
                        widget.maxVisible.toDouble(),
                      );
                      final cover = pos <= 1
                          ? widget.stackStep * pos
                          : widget.stackStep +
                                widget.stackDepthStep * (pos - 1);
                      return Transform.translate(
                        offset: Offset(0, -cover),
                        child: Transform.scale(
                          alignment: Alignment.topCenter,
                          scale: 1 - widget.stackScaleStep * pos,
                          child: RepaintBoundary(
                            child: widget.cardBuilder(context, index),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            if (visible > 0)
              Positioned.fill(
                child: Opacity(
                  opacity: flyOpacity,
                  child: Transform(
                    transform: Matrix4.translationValues(dx, 0, 0)
                      ..rotateZ(_rotationFor(dx)),
                    alignment: Alignment.center,
                    child: GestureDetector(
                      key: const ValueKey('capture-review-stack-top'),
                      behavior: HitTestBehavior.deferToChild,
                      onHorizontalDragStart: _onDragStart,
                      onHorizontalDragUpdate: _onDragUpdate,
                      onHorizontalDragEnd: _onDragEnd,
                      child: widget.cardBuilder(context, 0),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
