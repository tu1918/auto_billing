import 'dart:async';

import '../../ports/capture_source.dart';
import '../../ports/diagnostics.dart';
import '../usecases/capture_events.dart';

/// 采集轮询器：App 在前台时定时 drain，回到前台时立即补一次。
/// 所有失败都写诊断日志，不向界面抛异常。
final class CaptureRunner {
  CaptureRunner({
    required this.source,
    required this.capture,
    required this.diagnostics,
    this.interval = const Duration(seconds: 20),
  });

  final CaptureSource source;
  final CaptureEventsUseCase capture;
  final Diagnostics diagnostics;
  final Duration interval;

  Timer? _timer;
  bool _busy = false;

  bool get running => _timer != null;

  void start() {
    if (_timer != null) return;
    diagnostics.log(LogLevel.info, 'capture.runner_started', {
      'intervalSeconds': interval.inSeconds,
    });
    _timer = Timer.periodic(interval, (_) => unawaited(poll()));
    unawaited(poll());
  }

  void stop() {
    if (_timer == null) return;
    _timer?.cancel();
    _timer = null;
    diagnostics.log(LogLevel.info, 'capture.runner_stopped');
  }

  Future<CaptureReport?> poll() async {
    if (_busy) return null;
    _busy = true;
    try {
      final report = await capture();
      if (report.received > 0) {
        diagnostics.log(LogLevel.info, 'capture.runner_polled', {
          'received': report.received,
          'drafts': report.drafts,
          'issues': report.issues,
        });
      }
      return report;
    } catch (error, stack) {
      diagnostics.log(LogLevel.error, 'capture.runner_failed', {
        'error': '$error',
        'stack': '$stack',
      });
      return null;
    } finally {
      _busy = false;
    }
  }

  Future<CaptureStatus> status() async {
    try {
      return await source.status();
    } catch (error, stack) {
      diagnostics.log(LogLevel.error, 'capture.status_failed', {
        'error': '$error',
        'stack': '$stack',
      });
      return const CaptureStatus();
    }
  }

  Future<FileRef> exportDiagnostics() =>
      diagnostics.exportBundle(payload: const {'format': 'capture-export-1'});
}
