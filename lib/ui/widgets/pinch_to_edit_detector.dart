import 'package:flutter/widgets.dart';

/// 双指捏合进入主题编辑。用 [Listener] 而不是手势识别器，
/// 避免和列表滚动、页签横滑抢手势。
final class PinchToEditDetector extends StatefulWidget {
  const PinchToEditDetector({
    super.key,
    required this.onPinch,
    required this.child,
  });

  final VoidCallback onPinch;
  final Widget child;

  @override
  State<PinchToEditDetector> createState() => _PinchToEditDetectorState();
}

class _PinchToEditDetectorState extends State<PinchToEditDetector> {
  final Map<int, Offset> _pointers = {};
  double? _initialSpan;
  bool _fired = false;

  void _down(PointerDownEvent event) {
    _pointers[event.pointer] = event.position;
    if (_pointers.length == 2) {
      _initialSpan = _span;
      _fired = false;
    } else {
      _initialSpan = null;
    }
  }

  void _move(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.position;
    final initial = _initialSpan;
    if (_fired || initial == null || _pointers.length != 2) return;
    final current = _span;
    if (current == null) return;
    if (current < initial * 0.85) {
      _fired = true;
      _initialSpan = null;
      widget.onPinch();
    }
  }

  void _end(PointerEvent event) {
    _pointers.remove(event.pointer);
    if (_pointers.length < 2) {
      _initialSpan = null;
    }
  }

  double? get _span {
    if (_pointers.length != 2) return null;
    final points = _pointers.values.toList(growable: false);
    return (points[0] - points[1]).distance;
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _end,
      onPointerCancel: _end,
      child: widget.child,
    );
  }
}
