import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/capture_runner.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/parser/notify.dart';
import 'package:flowledger/infra/device/unsupported_device_bridge.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ports/txn_notifier.dart';

final t0 = DateTime(2026, 11, 9, 10, 30);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class SilentDiagnostics implements Diagnostics {
  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

final class RecordingNotifier implements TxnNotifier {
  final counts = <int>[];

  @override
  Future<NotifyState> status() async => NotifyState.granted;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> openSettings() async {}

  @override
  Future<bool> notifyNewTxns(int count) async {
    counts.add(count);
    return true;
  }
}

/// 每次 drain 都返回同一批事件；重复入库由 raw id 幂等拦住。
final class FakeWatcher implements BillingWatcher {
  FakeWatcher({required this.events});

  final List<CapturedEvent> events;
  int ackCount = 0;

  @override
  TxnSource get source => TxnSource.notify;

  @override
  int get parserVersion => notifyParserVersion;

  @override
  BillingEventParser get parser => parseNotifyEvent;

  @override
  Future<WatcherStatus> status() async => WatcherStatus(
    source: source,
    running: true,
    permissionGranted: true,
  );

  @override
  Future<List<CapturedEvent>> drain() async => events;

  @override
  Future<void> ack() async => ackCount++;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async {}
}

CapturedEvent notification({String id = 'e1'}) => CapturedEvent(
  id: id,
  kind: CaptureKind.wechatNotify,
  payload: '微信支付\n支付成功 ¥12.00 收款方: 便利店',
  occurredAt: t0,
  meta: const {'package': 'com.tencent.mm'},
);

Future<CaptureRunner> runnerWith(
  LedgerSession session,
  BillingWatcher watcher,
  TxnNotifier notifier,
) async {
  final registry = WatcherRegistry([watcher]);
  return CaptureRunner(
    registry: registry,
    capture: CaptureEventsUseCase(
      session: session,
      registry: registry,
      diagnostics: SilentDiagnostics(),
    ),
    diagnostics: SilentDiagnostics(),
    device: const UnsupportedDeviceBridge(),
    notifier: notifier,
  );
}

void main() {
  test('新增流水后发一条通知，重复事件不再提醒', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final notifier = RecordingNotifier();
    final runner = await runnerWith(
      session,
      FakeWatcher(events: [notification()]),
      notifier,
    );

    final first = await runner.poll();
    expect(first!.newTxns, 1);
    expect(notifier.counts, [1]);

    final second = await runner.poll();
    expect(second!.newTxns, 0);
    expect(notifier.counts, [1]);
    expect(session.view.txns, hasLength(1));
  });

  test('同批的两条重复来源各算一条新流水，交给人合并', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final notifier = RecordingNotifier();
    final runner = await runnerWith(
      session,
      FakeWatcher(
        events: [
          notification(id: 'e1'),
          notification(id: 'e2'),
        ],
      ),
      notifier,
    );

    final report = await runner.poll();

    expect(report!.stored, 2);
    expect(report.newTxns, 2);
    expect(notifier.counts, [2]);
    expect(
      session.view.pending.where(
        (item) => item.kind == PendingKind.mergeCandidate,
      ),
      hasLength(1),
    );
  });

  test('通知失败不影响采集结果', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final runner = await runnerWith(
      session,
      FakeWatcher(events: [notification()]),
      _ThrowingNotifier(),
    );

    final report = await runner.poll();

    expect(report, isNotNull);
    expect(report!.newTxns, 1);
    expect(session.view.txns, hasLength(1));
  });
}

final class _ThrowingNotifier implements TxnNotifier {
  @override
  Future<NotifyState> status() async => NotifyState.granted;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> openSettings() async {}

  @override
  Future<bool> notifyNewTxns(int count) async {
    throw StateError('通知渠道不可用');
  }
}
