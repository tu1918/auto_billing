import '../../domain/model/ledger_view.dart';
import '../../ports/billing_watcher.dart';

/// 非 Android 环境（测试、未来 iOS）不采集，只返回一个明确的状态。
final class UnsupportedBillingWatcher implements BillingWatcher {
  const UnsupportedBillingWatcher({
    required this.source,
    required this.parserVersion,
    required this.parser,
  });

  @override
  final TxnSource source;

  @override
  final int parserVersion;

  @override
  final BillingEventParser parser;

  @override
  Future<WatcherStatus> status() async => WatcherStatus(
    source: source,
    running: false,
    permissionGranted: false,
    setupHint: SetupHint.none,
  );

  @override
  Future<List<CapturedEvent>> drain() async => const [];

  @override
  Future<void> ack() async {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async {}
}
