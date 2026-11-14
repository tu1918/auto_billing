import 'dart:async';

import '../../ports/billing_watcher.dart';
import '../../ports/device_bridge.dart';
import '../../ports/diagnostics.dart';
import '../../ports/txn_notifier.dart';
import '../usecases/capture_events.dart';
import 'watcher_registry.dart';

/// 采集轮询器：App 在前台时定时 drain，回到前台时立即补一次。
/// 所有失败都写诊断日志，不向界面抛异常。
final class CaptureRunner {
  CaptureRunner({
    required this.registry,
    required this.capture,
    required this.diagnostics,
    required this.device,
    this.notifier,
    this.interval = const Duration(seconds: 20),
  });

  final WatcherRegistry registry;
  final CaptureEventsUseCase capture;
  final Diagnostics diagnostics;
  final DeviceBridge device;

  /// 识别到新增流水时发系统通知；测试与不支持通知的平台可以不传。
  final TxnNotifier? notifier;
  final Duration interval;

  Timer? _timer;
  bool _busy = false;
  final _reports = StreamController<CaptureReport>.broadcast();

  bool get running => _timer != null;

  /// 每轮真正写入了新证据时发一次，界面据此重建。
  Stream<CaptureReport> get reports => _reports.stream;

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
          'newTxns': report.newTxns,
        });
      }
      if (report.newTxns > 0) {
        await _notify(report.newTxns);
      }
      if (report.received > 0) _reports.add(report);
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

  Future<void> _notify(int count) async {
    final notifier = this.notifier;
    if (notifier == null) return;
    try {
      final posted = await notifier.notifyNewTxns(count);
      diagnostics.log(LogLevel.info, 'capture.notified', {
        'count': count,
        'posted': posted,
      });
    } catch (error, stack) {
      diagnostics.log(LogLevel.error, 'capture.notify_failed', {
        'count': count,
        'error': '$error',
        'stack': '$stack',
      });
    }
  }

  Future<CaptureOverview> status() async {
    try {
      return CaptureOverview(await registry.statusAll());
    } catch (error, stack) {
      diagnostics.log(LogLevel.error, 'capture.status_failed', {
        'error': '$error',
        'stack': '$stack',
      });
      return const CaptureOverview([]);
    }
  }

  Future<bool> saveFile(String path) => device.saveFile(path);

  Future<bool> shareFile(String path) => device.shareFile(path);

  Future<FileRef> exportDiagnostics() =>
      diagnostics.exportBundle(payload: const {'format': 'capture-export-1'});
}
