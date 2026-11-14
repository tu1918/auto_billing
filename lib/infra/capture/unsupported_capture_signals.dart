import '../../ports/capture_signals.dart';

/// 非 Android 平台没有落盘队列，不会产生唤醒信号。
final class UnsupportedCaptureSignals implements CaptureSignals {
  const UnsupportedCaptureSignals();

  @override
  Stream<String> get pending => const Stream<String>.empty();
}
