import '../../domain/model/ledger_view.dart';
import '../../ports/billing_watcher.dart';
import '../../ports/diagnostics.dart';

/// 采集来源注册表：一轮采集依次 drain 每个来源，只对拿到事件的来源 ack。
/// 单个来源出错不影响其他来源，失败写诊断而不是抛给界面。
final class WatcherRegistry {
  WatcherRegistry(Iterable<BillingWatcher> watchers, {this.diagnostics})
    : all = List.unmodifiable(watchers);

  final List<BillingWatcher> all;
  final Diagnostics? diagnostics;

  BillingWatcher? bySource(TxnSource source) {
    for (final watcher in all) {
      if (watcher.source == source) return watcher;
    }
    return null;
  }

  Future<List<WatchBatch>> drainAll() async {
    final batches = <WatchBatch>[];
    for (final watcher in all) {
      try {
        final events = await watcher.drain();
        if (events.isNotEmpty) {
          batches.add(WatchBatch(watcher: watcher, events: events));
        }
      } catch (error, stack) {
        diagnostics?.log(LogLevel.error, 'capture.watcher_failed', {
          'source': watcher.source.name,
          'phase': 'drain',
          'error': '$error',
          'stack': '$stack',
        });
      }
    }
    return batches;
  }

  Future<void> ackAll(Iterable<WatchBatch> batches) async {
    for (final batch in batches) {
      try {
        await batch.watcher.ack();
      } catch (error, stack) {
        diagnostics?.log(LogLevel.error, 'capture.watcher_ack_failed', {
          'source': batch.watcher.source.name,
          'error': '$error',
          'stack': '$stack',
        });
      }
    }
  }

  Future<List<WatcherStatus>> statusAll() async {
    final statuses = <WatcherStatus>[];
    for (final watcher in all) {
      statuses.add(await _statusOf(watcher));
    }
    return statuses;
  }

  Future<WatcherStatus> _statusOf(BillingWatcher watcher) async {
    try {
      return await watcher.status();
    } catch (error, stack) {
      diagnostics?.log(LogLevel.error, 'capture.watcher_status_failed', {
        'source': watcher.source.name,
        'error': '$error',
        'stack': '$stack',
      });
      return WatcherStatus(
        source: watcher.source,
        running: false,
        permissionGranted: false,
        lastError: '$error',
      );
    }
  }
}
