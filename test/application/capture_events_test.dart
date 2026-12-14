import 'package:flutter_test/flutter_test.dart';

import '../support/capture_test_support.dart';

import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/recognition/capture_recognizer.dart';
import 'package:flowledger/application/recognition/recognition_registry.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/wechat_transfer.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/parser/notify.dart';
import 'package:flowledger/domain/parser/sms.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/diagnostics.dart';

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
    this.failDrains = 0,
  });

  @override
  final TxnSource source;

  /// 每次 drain 都返回同一批事件，用来验证幂等跳过。
  final List<CapturedEvent> events;

  /// 前 N 次 drain 抛错，用来验证失败来源不影响其他来源、也不会被 ack。
  int failDrains;

  int ackCount = 0;

  @override
  Future<WatcherStatus> status() async =>
      WatcherStatus(source: source, running: true, permissionGranted: true);

  @override
  Future<List<CapturedEvent>> drain() async {
    if (failDrains > 0) {
      failDrains--;
      throw StateError('drain 不可用');
    }
    return events;
  }

  @override
  Future<void> ack() async => ackCount++;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async {}
}

Future<LedgerSession> emptySession() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

CaptureEventsUseCase useCaseWith(
  LedgerSession session,
  BillingWatcher watcher,
  Diagnostics diagnostics, {
  UiPrefsUseCase? uiPrefs,
  CsvParseResult Function(CapturedEvent event)? notify,
}) => CaptureEventsUseCase(
  session: session,
  registry: WatcherRegistry([watcher]),
  recognizers: RecognitionRegistry([
    LegacyCaptureRecognizer(
      id: 'notify',
      version: () => 7,
      kinds: const {CaptureKind.wechatNotify, CaptureKind.alipayNotify},
      parse: notify ?? parseNotifyEvent,
    ),
    LegacyCaptureRecognizer(
      id: 'sms',
      version: () => smsParserVersion,
      kinds: const {CaptureKind.bankSms},
      parse: parseSmsEvent,
    ),
    LegacyCaptureRecognizer(
      id: 'page',
      version: () => 1,
      kinds: const {
        CaptureKind.wechatPage,
        CaptureKind.alipayPage,
        CaptureKind.page,
      },
      parse: parsePaymentPageEvent,
    ),
    LegacyCaptureRecognizer(
      id: 'payment-method',
      version: () => 1,
      kinds: const {CaptureKind.paymentMethod},
      parse: parsePaymentMethodEvent,
    ),
  ]),
  diagnostics: diagnostics,
  uiPrefs: uiPrefs,
);

CapturedEvent notification({
  String id = 'e1',
  String payload = '微信支付\n支付成功 ¥12.00 收款方: 便利店',
  String? imageSha256,
}) => CapturedEvent(
  id: id,
  kind: CaptureKind.wechatNotify,
  payload: payload,
  occurredAt: t0,
  meta: {'package': 'com.tencent.mm', 'imageSha256': imageSha256 ?? ''},
);

Future<LedgerSession> sessionWithDeletedScreenshot({
  String imageSha256 = 'same-image',
}) async {
  final session = await emptySession();
  await session.run((tx) async {
    tx.append(
      (_, now) => RawCaptured(
        id: 'raw:old-page',
        deviceId: tx.deviceId,
        recordedAt: now,
        source: CaptureKind.wechatPage,
        payload: '微信支付\n支付成功 ¥12.00 收款方: 便利店',
        occurredAt: t0,
        meta: {'imageSha256': imageSha256},
      ),
    );
    tx.append(
      (_, now) => Parsed(
        id: 'parsed:old-page',
        deviceId: tx.deviceId,
        recordedAt: now,
        rawId: 'raw:old-page',
        parserVersion: 7,
        drafts: [
          TxnDraft(
            accountHint: '零钱',
            occurredAt: t0,
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '便利店',
            description: '微信支付页面',
            externalId: null,
            status: TxnStatus.ok,
            flowHint: FlowHint.none,
            rowIndex: 0,
          ),
        ],
        issues: const [],
      ),
    );
    tx.append(
      (_, now) => TxnDeleted(
        id: 'deleted:old-page',
        deviceId: tx.deviceId,
        recordedAt: now,
        txnId: 'txn:raw:old-page:0',
      ),
    );
  });
  return session;
}

CapturedEvent bankSms({String id = 'sms-1'}) => CapturedEvent(
  id: id,
  kind: CaptureKind.bankSms,
  payload: '【招商银行】您账户尾号1234于11月09日10:30支出12.00元，余额1000.00元',
  occurredAt: t0,
  meta: const {'sender': '95555'},
);

void main() {
  test('通知事件解析成流水，并保留原文与诊断日志', () async {
    final session = await emptySession();
    final diagnostics = RecordingDiagnostics();
    final watcher = FakeWatcher(
      source: TxnSource.notify,
      events: [notification()],
    );
    final useCase = useCaseWith(session, watcher, diagnostics);

    final report = await useCase();

    expect(report.received, 1);
    expect(report.stored, 1);
    expect(report.drafts, 1);
    expect(report.issues, 0);
    expect(report.newTxns, 1);
    expect(watcher.ackCount, 1);

    final raw = session.evidence.raws['raw:e1'];
    expect(raw, isNotNull);
    expect(raw!.source, CaptureKind.wechatNotify);
    expect(raw.payload, contains('¥12.00'));
    expect(raw.meta['package'], 'com.tencent.mm');

    final parsed = session.evidence.parsedByRaw['raw:e1'];
    expect(parsed!.parserVersion, 7);
    expect(parsed.drafts, hasLength(1));
    expect(session.view.txns.single.amountCents, 1200);
    expect(session.view.txns.single.accountId, 'acct:零钱');
    expect(session.view.txns.single.description, '微信支付通知');

    expect(
      diagnostics.logs.where((entry) => entry.event == 'capture.event'),
      hasLength(1),
    );
    expect(
      diagnostics.logs.where((entry) => entry.event == 'capture.applied'),
      hasLength(1),
    );
    final created = diagnostics.logs
        .where((entry) => entry.event == 'capture.txn_created')
        .single;
    expect(created.fields?['txnId'], session.view.txns.single.id);
    expect(created.fields?['rawId'], 'raw:e1');
  });

  test('银行短信写入余额，供后续对账使用', () async {
    final session = await emptySession();
    final watcher = FakeWatcher(source: TxnSource.sms, events: [bankSms()]);
    final useCase = useCaseWith(session, watcher, RecordingDiagnostics());

    final report = await useCase();

    expect(report.drafts, 1);
    final raw = session.evidence.raws['raw:sms-1'];
    expect(raw!.source, CaptureKind.bankSms);
    expect(raw.meta['balance'], '1000.00');
    expect(session.view.txns.single.accountId, 'acct:招商银行储蓄卡(1234)');
    expect(session.view.txns.single.amountCents, 1200);
    expect(session.view.txns.single.direction, Direction.outflow);
    expect(session.view.balancesCents['acct:招商银行储蓄卡(1234)'], -1200);
  });

  test('重复 drain 同一事件时按 raw id 幂等跳过', () async {
    final session = await emptySession();
    final diagnostics = RecordingDiagnostics();
    final watcher = FakeWatcher(
      source: TxnSource.notify,
      events: [notification()],
    );
    final useCase = useCaseWith(session, watcher, diagnostics);

    final first = await useCase();
    final second = await useCase();

    expect(first.stored, 1);
    expect(first.newTxns, 1);
    expect(second.received, 1);
    expect(second.stored, 0);
    expect(second.skipped, 1);
    expect(second.newTxns, 0);
    expect(session.evidence.raws, hasLength(1));
    expect(session.view.txns, hasLength(1));
    expect(watcher.ackCount, 2);
    expect(
      diagnostics.logs.where((entry) => entry.event == 'capture.event_skipped'),
      hasLength(1),
    );
  });

  test('删除后不再识别开启时同图截图不再次入账', () async {
    final session = await sessionWithDeletedScreenshot();
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    final diagnostics = RecordingDiagnostics();
    final watcher = FakeWatcher(
      source: TxnSource.notify,
      events: [notification(id: 'page-again', imageSha256: 'same-image')],
    );

    final report = await useCaseWith(
      session,
      watcher,
      diagnostics,
      uiPrefs: prefs,
    )();

    expect(report.received, 1);
    expect(report.stored, 0);
    expect(report.skipped, 1);
    expect(report.newTxns, 0);
    expect(session.evidence.raws.keys, ['raw:old-page']);
    expect(session.view.txns, isEmpty);
    final skipped = diagnostics.logs.singleWhere(
      (entry) => entry.event == 'capture.event_skipped',
    );
    expect(skipped.fields!['reason'], 'deleted_capture');
  });

  test('删除后不再识别关闭时同图截图重新恢复并入账', () async {
    final session = await sessionWithDeletedScreenshot();
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await prefs.setIgnoreDeletedCaptures(false);
    final watcher = FakeWatcher(
      source: TxnSource.notify,
      events: [notification(id: 'page-again', imageSha256: 'same-image')],
    );

    final report = await useCaseWith(
      session,
      watcher,
      RecordingDiagnostics(),
      uiPrefs: prefs,
    )();

    expect(report.received, 1);
    expect(report.stored, 1);
    expect(report.skipped, 0);
    expect(session.view.txns.single.amountCents, 1200);
    expect(session.evidence.decisions.whereType<TxnRestored>(), hasLength(1));
  });

  test('删除后不再识别关闭时同一账单的新截图重新入账', () async {
    final session = await sessionWithDeletedScreenshot();
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await prefs.setIgnoreDeletedCaptures(false);
    final watcher = FakeWatcher(
      source: TxnSource.notify,
      events: [notification(id: 'page-reshot', imageSha256: 'new-image')],
    );

    final report = await useCaseWith(
      session,
      watcher,
      RecordingDiagnostics(),
      uiPrefs: prefs,
    )();

    expect(report.received, 1);
    expect(report.stored, 1);
    expect(report.skipped, 0);
    expect(session.view.txns.single.amountCents, 1200);
  });

  test('结果页与等待收货详情截图作为同一笔主证据合并', () async {
    final session = await emptySession();
    final watcher = FakeWatcher(
      source: TxnSource.page,
      events: [
        CapturedEvent(
          id: 'alipay-result',
          kind: CaptureKind.alipayPage,
          payload: [
            '支付成功',
            '¥170.55',
            '商户全称',
            '天猫',
            '支付时间',
            '2026-12-14 09:34:31',
            '付款方式',
            '工商银行储蓄卡(5590)',
          ].join('\n'),
          occurredAt: t0,
          meta: const {
            'package': 'ios.alipay',
            'activity': 'ios.shortcut',
            'pageKind': 'result',
            'manual': 'true',
            'imageSha256': 'result-image',
          },
        ),
        CapturedEvent(
          id: 'alipay-detail',
          kind: CaptureKind.alipayPage,
          payload: [
            '账单详情',
            '天猫',
            'ba**店',
            '-170.55',
            '等待确认收货',
            '焕新折扣',
            '-30.10',
            '支付时间',
            '2026-12-14 09:34:31',
            '付款方式',
            '工商银行储蓄卡(5590)',
          ].join('\n'),
          occurredAt: t0,
          meta: const {
            'package': 'ios.alipay',
            'activity': 'ios.shortcut',
            'pageKind': 'detail',
            'manual': 'true',
            'imageSha256': 'detail-image',
          },
        ),
      ],
    );

    final report = await useCaseWith(
      session,
      watcher,
      RecordingDiagnostics(),
    )();

    expect(report.stored, 2);
    expect(report.drafts, 2);
    expect(report.issues, 0);
    expect(session.evidence.raws, hasLength(2));
    expect(session.view.txns, hasLength(1));
    expect(session.view.txns.single.amountCents, 17055);
    expect(session.view.txns.single.accountId, 'acct:工商银行储蓄卡(5590)');
  });

  test('解析失败也保留原文，并把问题挂到同一条 raw 上', () async {
    final session = await emptySession();
    final diagnostics = RecordingDiagnostics();
    final watcher = FakeWatcher(
      source: TxnSource.notify,
      events: [notification(id: 'e-bad', payload: '支付宝\n一条没有金额的通知')],
    );
    final useCase = useCaseWith(session, watcher, diagnostics);

    final report = await useCase();

    expect(report.stored, 1);
    expect(report.drafts, 0);
    expect(report.issues, 1);
    final parsed = session.evidence.parsedByRaw['raw:e-bad']!;
    expect(parsed.issues, hasLength(1));
    expect(parsed.issues.single.field, '金额');
    expect(
      diagnostics.logs.where((entry) => entry.event == 'capture.event'),
      hasLength(1),
    );
    expect(
      (diagnostics.logs
              .singleWhere((entry) => entry.event == 'capture.event')
              .fields!['payload']
          as String),
      contains('没有金额'),
    );
  });

  test('解析器抛异常时仍写入原文，问题记为采集异常', () async {
    final session = await emptySession();
    final diagnostics = RecordingDiagnostics();
    final watcher = FakeWatcher(
      source: TxnSource.notify,
      events: [notification(id: 'e-throw')],
    );
    final useCase = useCaseWith(
      session,
      watcher,
      diagnostics,
      notify: (_) => throw StateError('解析器崩了'),
    );

    final report = await useCase();

    expect(report.stored, 1);
    expect(report.issues, 1);
    final raw = session.evidence.raws['raw:e-throw'];
    expect(raw!.payload, contains('¥12.00'));
    final parsed = session.evidence.parsedByRaw['raw:e-throw']!;
    expect(parsed.issues.single.field, '采集');
    expect(parsed.issues.single.message, contains('解析器崩了'));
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
      'recognize',
    );
    expect(watcher.ackCount, 1);
  });

  test('C-10 每个来源单独记录 drain 结果，失败来源不影响其他来源', () async {
    final session = await emptySession();
    final diagnostics = RecordingDiagnostics();
    final notify = FakeWatcher(
      source: TxnSource.notify,
      events: [notification()],
    );
    final sms = FakeWatcher(
      source: TxnSource.sms,
      events: [bankSms()],
      failDrains: 1,
    );
    final useCase = CaptureEventsUseCase(
      session: session,
      registry: WatcherRegistry([notify, sms], diagnostics: diagnostics),
      recognizers: legacyRecognitionRegistry(
        notify: parseNotifyEvent,
        sms: parseSmsEvent,
        page: parsePaymentPageEvent,
        method: parsePaymentMethodEvent,
      ),
      diagnostics: diagnostics,
    );

    final first = await useCase();

    expect(first.perSource[TxnSource.notify], 1);
    expect(first.perSource[TxnSource.sms], 0);
    expect(first.stored, 1);
    expect(notify.ackCount, 1);
    expect(sms.ackCount, 0);

    final failed = diagnostics.logs
        .where((entry) => entry.event == 'capture.watcher_failed')
        .toList();
    expect(failed, hasLength(1));
    expect(failed.single.level, LogLevel.error);
    expect(failed.single.fields!['source'], 'sms');
    expect(failed.single.fields!['phase'], 'drain');

    final drained = {
      for (final entry in diagnostics.logs)
        if (entry.event == 'capture.watcher_drained')
          entry.fields!['source'] as String: entry.fields!,
    };
    expect(drained.keys, containsAll(['notify', 'sms']));
    expect(drained['notify']!['received'], 1);
    expect(drained['notify']!['stored'], 1);
    expect(drained['notify']!['skipped'], 0);
    expect(drained['sms']!['received'], 0);
    expect(drained['sms']!['stored'], 0);
    expect(drained['sms']!['skipped'], 0);

    // 失败来源没有被 ack，下一次 drain 还能拿到同一批事件。
    final second = await useCase();

    expect(second.perSource[TxnSource.notify], 1);
    expect(second.perSource[TxnSource.sms], 1);
    expect(second.stored, 1);
    expect(second.skipped, 1);
    expect(sms.ackCount, 1);
    expect(session.evidence.raws.keys, containsAll(['raw:e1', 'raw:sms-1']));
  });

  test('空队列不写账本也不 ack', () async {
    final session = await emptySession();
    final watcher = FakeWatcher(source: TxnSource.notify, events: const []);
    final useCase = useCaseWith(session, watcher, RecordingDiagnostics());

    final report = await useCase();

    expect(report.received, 0);
    expect(watcher.ackCount, 0);
    expect(session.evidence.raws, isEmpty);
  });

  test('C-04 采集写入事件 op，skipped 页也有 Parsed', () async {
    final session = await emptySession();
    final watcher = FakeWatcher(
      source: TxnSource.page,
      events: [
        CapturedEvent(
          id: 'e1',
          kind: CaptureKind.wechatPage,
          payload: [
            '转账给 方晶',
            '1.00',
            '待对方收款',
            '零钱',
            '转账时间',
            '2026年11月14日 10:05:21',
          ].join('\n'),
          occurredAt: t0,
          meta: const {
            'package': 'com.tencent.mm',
            'activity':
                'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
          },
        ),
      ],
    );
    await useCaseWith(session, watcher, RecordingDiagnostics())();

    final events = session.evidence.decisions
        .whereType<WechatTransferEvent>()
        .toList();
    expect(events, hasLength(1));
    expect(events.single.eventKind, WechatTransferEventKind.initiated);
    expect(events.single.sourceRawId, 'raw:e1');
    expect(session.evidence.parsedByRaw['raw:e1']!.drafts, isEmpty);
    expect(session.view.txns.single.status, TxnStatus.pending);
  });

  test('C-04b 支付成功页的推断时间写进事件 op，重放后仍能校正', () async {
    final session = await emptySession();
    final watcher = FakeWatcher(
      source: TxnSource.page,
      events: [
        CapturedEvent(
          id: 'e-result',
          kind: CaptureKind.wechatPage,
          payload: ['支付成功', '待胡子怡确认收款', '0.01', '完成'].join('\n'),
          occurredAt: t0,
          meta: const {
            'package': 'com.tencent.mm',
            'activity': 'com.tencent.mm.framework.app.UIPageFragmentActivity',
          },
        ),
      ],
    );
    await useCaseWith(session, watcher, RecordingDiagnostics())();

    final event = session.evidence.decisions
        .whereType<WechatTransferEvent>()
        .single;
    expect(event.timeInferred, isTrue);
    expect(event.occurredAt, t0);
  });

  test('C-04c 收款页的实际收款时间写进事件 op', () async {
    final session = await emptySession();
    final watcher = FakeWatcher(
      source: TxnSource.page,
      events: [
        CapturedEvent(
          id: 'e-confirm',
          kind: CaptureKind.wechatPage,
          payload: [
            '方筱艳已收款',
            '1.00',
            '转账时间',
            '2026年12月09日 20:00:29',
            '收款时间',
            '2026年12月09日 20:04:31',
            '账单详情',
          ].join('\n'),
          occurredAt: t0,
          meta: const {
            'package': 'com.tencent.mm',
            'activity':
                'com.tencent.mm.plugin.remittance.ui.RemittanceDetailUI',
          },
        ),
      ],
    );
    await useCaseWith(session, watcher, RecordingDiagnostics())();

    final event = session.evidence.decisions
        .whereType<WechatTransferEvent>()
        .single;
    expect(event.occurredAt, DateTime(2026, 12, 9, 20, 0, 29));
    expect(event.receivedAt, DateTime(2026, 12, 9, 20, 4, 31));
  });
}
