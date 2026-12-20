import 'package:flutter_test/flutter_test.dart';

import '../support/capture_test_support.dart';

import 'package:flowledger/application/capture/capture_runner.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/recognition/recognition_registry.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/infra/device/unsupported_device_bridge.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ports/txn_notifier.dart';
import 'package:flowledger/ports/ui_prefs.dart';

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
  final txnIds = <String?>[];

  @override
  Future<NotifyState> status() async => NotifyState.granted;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> openSettings() async {}

  @override
  Future<bool> notifyNewTxns(int count, {String? txnId}) async {
    counts.add(count);
    txnIds.add(txnId);
    return true;
  }

  final accountConfirmations = <({int count, String? txnId})>[];

  @override
  Future<bool> notifyAccountConfirmation(int count, {String? txnId}) async {
    accountConfirmations.add((count: count, txnId: txnId));
    return true;
  }

  @override
  Stream<String> get openTxnRequests => const Stream.empty();

  @override
  Future<String?> takePendingTxnId() async => null;

  final transfers = <({String title, String body})>[];

  @override
  Future<bool> notifyWechatTransfer({
    required String title,
    required String body,
  }) async {
    transfers.add((title: title, body: body));
    return true;
  }

  @override
  Future<bool> notifyCaptureMissed() async {
    missed++;
    return true;
  }

  int missed = 0;
}

/// 每次 drain 都返回同一批事件；重复入库由 raw id 幂等拦住。
final class FakeWatcher implements BillingWatcher {
  FakeWatcher({required this.events, this.source = TxnSource.notify});

  final List<CapturedEvent> events;
  int ackCount = 0;

  @override
  final TxnSource source;

  @override
  Future<WatcherStatus> status() async =>
      WatcherStatus(source: source, running: true, permissionGranted: true);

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
  TxnNotifier notifier, {
  RecognitionRegistry? recognizers,
  UiPrefsUseCase? prefs,
}) async {
  final registry = WatcherRegistry([watcher]);
  return CaptureRunner(
    registry: registry,
    capture: CaptureEventsUseCase(
      session: session,
      registry: registry,
      recognizers:
          recognizers ??
          legacyRecognitionRegistry(
            notify: parseNotifyEvent,
            sms: parseSmsEvent,
            page: parsePaymentPageEvent,
            method: parsePaymentMethodEvent,
          ),
      diagnostics: SilentDiagnostics(),
    ),
    diagnostics: SilentDiagnostics(),
    device: const UnsupportedDeviceBridge(),
    notifier: notifier,
    uiPrefs: prefs,
  );
}

CsvParseResult unreadAccountDraft(CapturedEvent event) => CsvParseResult(
  drafts: [
    TxnDraft(
      accountHint: '招商银行储蓄卡',
      occurredAt: t0,
      amountCents: 1200,
      direction: Direction.outflow,
      counterparty: '便利店',
      description: '午饭',
      externalId: null,
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: 1,
      accountInferred: true,
    ),
  ],
);

void main() {
  test('没有业务草稿时入口不发送新流水通知', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final notifier = RecordingNotifier();
    final watcher = FakeWatcher(
      source: TxnSource.page,
      events: [
        CapturedEvent(
          id: 'unrecognized-page',
          kind: CaptureKind.page,
          payload: '今天天气 22 度',
          occurredAt: t0,
        ),
      ],
    );
    final runner = await runnerWith(
      session,
      watcher,
      notifier,
      recognizers: legacyRecognitionRegistry(
        page: (_) => const CsvParseResult(),
      ),
    );

    final commit = await runner.poll();

    expect(commit?.newTxnIds, isEmpty);
    expect(notifier.counts, isEmpty);
  });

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
    expect(notifier.txnIds, ['txn:raw:e1:0']);

    final second = await runner.poll();
    expect(second!.newTxns, 0);
    expect(notifier.counts, [1]);
    expect(session.view.txnsOf(), hasLength(1));
  });

  test('用户分享截图没识别出流水时发「未识别到流水」通知', () async {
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
        source: TxnSource.page,
        events: [
          CapturedEvent(
            id: 'share-unrecognized',
            kind: CaptureKind.page,
            payload: '今天天气 22 度',
            occurredAt: t0,
            meta: const {'package': 'android.share', 'manual': 'true'},
          ),
        ],
      ),
      notifier,
      recognizers: legacyRecognitionRegistry(
        page: (_) => const CsvParseResult(),
      ),
    );

    final report = await runner.poll();

    expect(report!.manualReceived, 1);
    expect(report.newReviewIds, isEmpty);
    expect(notifier.missed, 1);
    expect(notifier.counts, isEmpty);
  });

  test('后台采集没有草稿时不发「未识别到流水」通知', () async {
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
        source: TxnSource.page,
        events: [
          CapturedEvent(
            id: 'background-page',
            kind: CaptureKind.page,
            payload: '今天天气 22 度',
            occurredAt: t0,
          ),
        ],
      ),
      notifier,
      recognizers: legacyRecognitionRegistry(
        page: (_) => const CsvParseResult(),
      ),
    );

    await runner.poll();

    expect(notifier.missed, 0);
  });

  test('关闭「未识别流水通知」后分享截图失败不再提醒', () async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await prefs.setNotificationEnabled(
      TxnNotifyType.captureMissed,
      enabled: false,
    );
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
        source: TxnSource.page,
        events: [
          CapturedEvent(
            id: 'share-disabled',
            kind: CaptureKind.page,
            payload: '今天天气 22 度',
            occurredAt: t0,
            meta: const {'package': 'android.share', 'manual': 'true'},
          ),
        ],
      ),
      notifier,
      recognizers: legacyRecognitionRegistry(
        page: (_) => const CsvParseResult(),
      ),
      prefs: prefs,
    );

    await runner.poll();

    expect(notifier.missed, 0);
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
    expect(session.view.txnsOf(), hasLength(1));
  });

  test('发起转账也发一条通知，确认后再发一条', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final notifier = RecordingNotifier();
    final events = <CapturedEvent>[
      CapturedEvent(
        id: 'e-pending',
        kind: CaptureKind.wechatPage,
        payload: ['待胡子怡收款', '0.01', '转账时间', '2026年11月14日 22:49:25'].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'com.tencent.mm',
          'activity': 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
        },
      ),
    ];
    final runner = await runnerWith(
      session,
      FakeWatcher(source: TxnSource.page, events: events),
      notifier,
      recognizers: legacyRecognitionRegistry(page: parsePaymentPageEvent),
    );

    await runner.poll();

    expect(notifier.transfers, hasLength(1));
    expect(notifier.transfers.single.title, '微信转账已发起');
    expect(notifier.transfers.single.body, contains('胡子怡 ¥0.01 待对方确认'));
    expect(notifier.transfers.single.body, contains('待确定出账账户'));

    // 同一状态再采一次不重复提醒。
    await runner.poll();
    expect(notifier.transfers, hasLength(1));

    events.add(
      CapturedEvent(
        id: 'e-confirmed',
        kind: CaptureKind.wechatPage,
        payload: [
          '胡子怡己收款',
          '0.01',
          '转账时间',
          '2026年11月14日 22:49:25',
          '收款时间',
          '2026年11月14日 23:11:58',
        ].join('\n'),
        occurredAt: t0,
        meta: const {
          'package': 'com.tencent.mm',
          'activity': 'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
        },
      ),
    );
    await runner.poll();

    expect(notifier.transfers, hasLength(2));
    expect(notifier.transfers.last.title, '微信转账已确认');
    expect(notifier.transfers.last.body, contains('胡子怡 ¥0.01 已收款'));
  });

  test('新增流水账户未定时单独发「支出账户确认」通知', () async {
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
        source: TxnSource.page,
        events: [
          CapturedEvent(
            id: 'e-unread',
            kind: CaptureKind.page,
            payload: '便利店 12.00',
            occurredAt: t0,
          ),
        ],
      ),
      notifier,
      recognizers: legacyRecognitionRegistry(page: unreadAccountDraft),
    );

    await runner.poll();

    expect(notifier.accountConfirmations, hasLength(1));
    expect(notifier.accountConfirmations.single.count, 1);
    expect(notifier.accountConfirmations.single.txnId, isNotNull);
    expect(notifier.counts, [1]);
  });

  test('账户确认与新流水可以按类型分别关闭', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final notifier = RecordingNotifier();
    final prefs = UiPrefsUseCase(
      store: MemoryUiPrefsStore(),
      notifications: const {TxnNotifyType.newTxn},
    );
    final runner = await runnerWith(
      session,
      FakeWatcher(
        source: TxnSource.page,
        events: [
          CapturedEvent(
            id: 'e-unread',
            kind: CaptureKind.page,
            payload: '便利店 12.00',
            occurredAt: t0,
          ),
        ],
      ),
      notifier,
      recognizers: legacyRecognitionRegistry(page: unreadAccountDraft),
      prefs: prefs,
    );

    await runner.poll();

    expect(notifier.accountConfirmations, isEmpty);
    expect(notifier.counts, [1]);
  });

  test('关闭微信转账类型后不再发转账通知', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final notifier = RecordingNotifier();
    final prefs = UiPrefsUseCase(
      store: MemoryUiPrefsStore(),
      notifications: const {TxnNotifyType.newTxn},
    );
    final runner = await runnerWith(
      session,
      FakeWatcher(
        source: TxnSource.page,
        events: [
          CapturedEvent(
            id: 'e-pending',
            kind: CaptureKind.wechatPage,
            payload: [
              '待胡子怡收款',
              '0.01',
              '转账时间',
              '2026年11月14日 22:49:25',
            ].join('\n'),
            occurredAt: t0,
            meta: const {
              'package': 'com.tencent.mm',
              'activity':
                  'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
            },
          ),
        ],
      ),
      notifier,
      recognizers: legacyRecognitionRegistry(page: parsePaymentPageEvent),
      prefs: prefs,
    );

    await runner.poll();

    expect(notifier.transfers, isEmpty);
  });

  test('对方收款后发一条转账通知；缺出账账户时明确提示', () async {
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
        source: TxnSource.page,
        events: [
          CapturedEvent(
            id: 'e-pending',
            kind: CaptureKind.wechatPage,
            payload: [
              '待胡子怡收款',
              '0.01',
              '转账时间',
              '2026年11月14日 22:49:25',
            ].join('\n'),
            occurredAt: t0,
            meta: const {
              'package': 'com.tencent.mm',
              'activity':
                  'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
            },
          ),
          CapturedEvent(
            id: 'e-confirmed',
            kind: CaptureKind.wechatPage,
            payload: [
              '胡子怡己收款',
              '0.01',
              '转账时间',
              '2026年11月14日 22:49:25',
              '收款时间',
              '2026年11月14日 23:11:58',
            ].join('\n'),
            occurredAt: t0,
            meta: const {
              'package': 'com.tencent.mm',
              'activity':
                  'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
            },
          ),
        ],
      ),
      notifier,
    );

    await runner.poll();

    expect(notifier.transfers, hasLength(1));
    expect(notifier.transfers.single.title, '微信转账已确认');
    expect(notifier.transfers.single.body, contains('胡子怡 ¥0.01 已收款'));
    expect(notifier.transfers.single.body, contains('待确定出账账户'));

    // 同一状态再采一次不重复提醒。
    await runner.poll();
    expect(notifier.transfers, hasLength(1));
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
  Future<bool> notifyNewTxns(int count, {String? txnId}) async {
    throw StateError('通知渠道不可用');
  }

  @override
  Future<bool> notifyAccountConfirmation(int count, {String? txnId}) async {
    throw StateError('通知渠道不可用');
  }

  @override
  Stream<String> get openTxnRequests => const Stream.empty();

  @override
  Future<String?> takePendingTxnId() async => null;

  @override
  Future<bool> notifyWechatTransfer({
    required String title,
    required String body,
  }) async {
    throw StateError('通知渠道不可用');
  }

  @override
  Future<bool> notifyCaptureMissed() async => true;
}
