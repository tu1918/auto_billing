import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/recognition/capture_recognizer.dart';
import 'package:flowledger/application/recognition/recognition_registry.dart';

import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/diagnostics.dart';

final t0 = DateTime(2026, 11, 9, 10, 30);

final class RecordingDiagnostics implements Diagnostics {
  final logs =
      <({LogLevel level, String event, Map<String, Object?>? fields})>[];

  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {
    logs.add((level: level, event: event, fields: fields));
  }

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

final class FakeWatcher implements BillingWatcher {
  FakeWatcher({
    required this.source,
    this.events = const [],
    this.failDrain = false,
    this.failStatus = false,
    WatcherStatus? watcherStatus,
  }) : watcherStatus =
           watcherStatus ??
           WatcherStatus(
             source: source,
             running: true,
             permissionGranted: true,
           );

  @override
  final TxnSource source;

  final List<CapturedEvent> events;
  final bool failDrain;
  final bool failStatus;
  WatcherStatus watcherStatus;

  int drainCount = 0;
  int ackCount = 0;
  int startCount = 0;
  int stopCount = 0;
  int permissionCount = 0;

  @override
  Future<WatcherStatus> status() async {
    if (failStatus) throw StateError('status 不可用');
    return watcherStatus;
  }

  @override
  Future<List<CapturedEvent>> drain() async {
    drainCount++;
    if (failDrain) throw StateError('drain 不可用');
    return events;
  }

  @override
  Future<void> ack() async => ackCount++;

  @override
  Future<void> start() async => startCount++;

  @override
  Future<void> stop() async => stopCount++;

  @override
  Future<void> requestPermission() async => permissionCount++;
}

CapturedEvent notification({String id = 'e1'}) => CapturedEvent(
  id: id,
  kind: CaptureKind.wechatNotify,
  payload: '微信支付\n支付成功 ¥12.00 收款方: 便利店',
  occurredAt: t0,
  meta: const {'package': 'com.tencent.mm'},
);

void main() {
  test('W-01 注册表按来源 drain，只确认有事件的来源', () async {
    final notify = FakeWatcher(
      source: TxnSource.notify,
      events: [notification()],
    );
    final sms = FakeWatcher(source: TxnSource.sms, events: const []);
    final registry = WatcherRegistry([notify, sms]);

    final batches = await registry.drainAll();
    expect(batches, hasLength(1));
    expect(batches.single.watcher.source, TxnSource.notify);
    expect(batches.single.events, hasLength(1));

    await registry.ackAll(batches);
    expect(notify.ackCount, 1);
    expect(sms.ackCount, 0);
  });

  test('W-02 单个来源 drain 抛错时继续其他来源，并写诊断', () async {
    final diagnostics = RecordingDiagnostics();
    final notify = FakeWatcher(source: TxnSource.notify, failDrain: true);
    final sms = FakeWatcher(
      source: TxnSource.sms,
      events: [
        CapturedEvent(
          id: 'sms-1',
          kind: CaptureKind.bankSms,
          payload: '【招商银行】您账户尾号1234于11月09日10:30支出12.00元，余额1000.00元',
          occurredAt: t0,
        ),
      ],
    );
    final registry = WatcherRegistry([notify, sms], diagnostics: diagnostics);

    final batches = await registry.drainAll();

    expect(batches.single.watcher.source, TxnSource.sms);
    expect(sms.drainCount, 1);
    expect(
      diagnostics.logs.where(
        (entry) => entry.event == 'capture.watcher_failed',
      ),
      hasLength(1),
    );
    expect(
      diagnostics.logs
          .singleWhere((entry) => entry.event == 'capture.watcher_failed')
          .fields!['phase'],
      'drain',
    );
  });

  test('W-03 状态读取失败时返回未授权状态，不抛异常', () async {
    final diagnostics = RecordingDiagnostics();
    final notify = FakeWatcher(
      source: TxnSource.notify,
      watcherStatus: const WatcherStatus(
        source: TxnSource.notify,
        running: true,
        permissionGranted: true,
        pending: 2,
      ),
    );
    final sms = FakeWatcher(source: TxnSource.sms, failStatus: true);
    final registry = WatcherRegistry([notify, sms], diagnostics: diagnostics);

    final statuses = await registry.statusAll();
    final overview = CaptureOverview(statuses);

    expect(statuses, hasLength(2));
    expect(statuses.first.permissionGranted, isTrue);
    expect(statuses.first.pending, 2);
    expect(statuses.last.source, TxnSource.sms);
    expect(statuses.last.permissionGranted, isFalse);
    expect(statuses.last.running, isFalse);
    expect(statuses.last.lastError, isNotNull);
    expect(overview.pending, 2);
    expect(overview.anyRunning, isTrue);
    expect(
      diagnostics.logs.where(
        (entry) => entry.event == 'capture.watcher_status_failed',
      ),
      hasLength(1),
    );
  });

  test('W-04 按来源查找 watcher', () async {
    final notify = FakeWatcher(source: TxnSource.notify);
    final sms = FakeWatcher(source: TxnSource.sms);
    final registry = WatcherRegistry([notify, sms]);

    expect(registry.all, hasLength(2));
    expect(registry.bySource(TxnSource.notify), same(notify));
    expect(registry.bySource(TxnSource.sms), same(sms));
    expect(registry.bySource(TxnSource.csv), isNull);
  });
  test('旧队列事件没有 trigger 元数据时仍进入统一识别入口', () async {
    final event = CapturedEvent(
      id: 'legacy-1',
      kind: CaptureKind.page,
      payload: '支付成功\n-12.00\n支付时间 2026-12-14 10:00:00\n付款方式 零钱',
      occurredAt: DateTime(2026, 12, 14, 10),
      meta: const {'package': 'ios.manual', 'manual': 'true'},
    );
    final registry = RecognitionRegistry([
      LegacyCaptureRecognizer(
        id: 'legacy-page',
        version: () => 1,
        kinds: const {CaptureKind.page},
        parse: parsePaymentPageEvent,
      ),
    ]);

    final recognized = await registry.recognize(
      RecognitionRequest(event: event),
    );

    expect(recognized.recognizerId, 'legacy-page');
    expect(recognized.result.drafts.single.amountCents, 1200);
  });
}
