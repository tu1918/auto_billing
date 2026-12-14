import 'package:flutter_test/flutter_test.dart';

import '../support/capture_test_support.dart';

import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/model/payment_method.dart';
import 'package:flowledger/domain/parser/payment_page.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/capture_trace.dart';
import 'package:flowledger/ports/diagnostics.dart';

final t0 = DateTime(2026, 12, 9, 18, 36);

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

final class RecordingTrace implements CaptureTrace {
  final events = <({String event, Map<String, Object?> fields})>[];

  @override
  Future<void> log(String event, Map<String, Object?> fields) async {
    events.add((event: event, fields: fields));
  }
}

final class FakeWatcher implements BillingWatcher {
  FakeWatcher({required this.events});

  @override
  TxnSource get source => TxnSource.page;

  final List<CapturedEvent> events;

  int ackCount = 0;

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

CapturedEvent paymentMethodEvent() => CapturedEvent(
  id: 'method-1',
  kind: CaptureKind.paymentMethod,
  payload: '工商银行\n储蓄卡(5590)\n优先使用此方式，按支付顺序完成付款',
  occurredAt: t0,
  meta: const {
    'package': 'com.taobao.taobao',
    'activity': 'com.alipay.android.msp.ui.views.MspContainerActivity',
    'pageKind': 'paymentMethod',
  },
);

void main() {
  test('payment-method events parse into observations without drafts', () {
    final result = parsePaymentPageEvent(paymentMethodEvent());

    expect(result.drafts, isEmpty);
    expect(result.issues, isEmpty);
    expect(result.paymentMethod?.platform, PaymentMethodPlatform.alipay);
    expect(result.paymentMethod?.method, '工商银行储蓄卡(5590)');
    expect(result.paymentMethod?.occurredAt, t0);
  });

  test('a later result page uses the latest payment-method observation', () {
    final result = parsePaymentPage(
      PaymentPageText(
        packageName: 'com.taobao.taobao',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: const ['支付成功', '支付金额 89.90 元'],
        paymentMethodHint: PaymentMethodObservation(
          platform: PaymentMethodPlatform.alipay,
          method: '招商银行信用卡(8388)',
          occurredAt: t0,
          packageName: 'com.taobao.taobao',
          activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        ),
      ),
      recordedAt: t0,
    );

    expect(result.issues, isEmpty);
    final draft = result.drafts.single;
    expect(draft.accountHint, '招商银行信用卡(8388)');
    // 用户亲自选的付款方式，支付成功直接应用，不再算未读。
    expect(draft.accountInferred, isFalse);
    expect(result.paymentOutcome?.outcome, PaymentOutcome.success);
  });

  test('Parsed serializes and deserializes payment-method observations', () {
    final observation = PaymentMethodObservation(
      platform: PaymentMethodPlatform.alipay,
      method: '招商银行信用卡(8388)',
      occurredAt: t0,
      packageName: 'com.taobao.taobao',
      activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
    );

    final parsed = Parsed(
      id: 'parsed-1',
      deviceId: 'dev',
      recordedAt: t0,
      rawId: 'raw-1',
      parserVersion: 1,
      drafts: const [],
      issues: const [],
      paymentMethod: observation,
    );

    final restored = Parsed.fromJson(parsed.toJson());

    expect(restored.paymentMethod?.method, '招商银行信用卡(8388)');
    expect(restored.paymentMethod?.platform, PaymentMethodPlatform.alipay);
  });

  test('Parsed serializes and deserializes payment outcomes', () {
    final parsed = Parsed(
      id: 'parsed-1',
      deviceId: 'dev',
      recordedAt: t0,
      rawId: 'raw-1',
      parserVersion: 1,
      drafts: const [],
      issues: const [],
      paymentOutcome: const PaymentOutcomeObservation(
        platform: PaymentMethodPlatform.wechat,
        outcome: PaymentOutcome.cancel,
      ),
    );

    final restored = Parsed.fromJson(parsed.toJson());

    expect(restored.paymentOutcome?.platform, PaymentMethodPlatform.wechat);
    expect(restored.paymentOutcome?.outcome, PaymentOutcome.cancel);
  });

  test('cancel result page produces an outcome without drafts', () {
    final result = parsePaymentPage(
      const PaymentPageText(
        packageName: 'com.taobao.taobao',
        activity: 'com.alipay.android.msp.ui.views.MspContainerActivity',
        lines: ['支付已取消', '支付金额 89.90 元'],
        pageKind: PageKind.cancel,
      ),
      recordedAt: t0,
    );

    expect(result.drafts, isEmpty);
    expect(result.issues, isEmpty);
    expect(result.paymentOutcome?.platform, PaymentMethodPlatform.alipay);
    expect(result.paymentOutcome?.outcome, PaymentOutcome.cancel);
  });

  test(
    'payment-method events are stored as evidence without transactions',
    () async {
      final session = LedgerSession(
        store: MemoryStore(),
        clock: FixedClock(),
        idGen: SeqIdGen(),
        deviceId: 'dev',
      );
      await session.load();
      final watcher = FakeWatcher(events: [paymentMethodEvent()]);
      final useCase = CaptureEventsUseCase(
        session: session,
        registry: WatcherRegistry([watcher]),
        recognizers: legacyRecognitionRegistry(
          notify: parseNotifyEvent,
          sms: parseSmsEvent,
          page: parsePaymentPageEvent,
          method: parsePaymentMethodEvent,
        ),
        diagnostics: RecordingDiagnostics(),
      );

      final report = await useCase();

      expect(report.drafts, 0);
      expect(report.newTxns, 0);
      expect(report.stored, 1);
      final parsed = session.evidence.parsedByRaw['raw:method-1'];
      expect(parsed?.paymentMethod?.method, '工商银行储蓄卡(5590)');
      expect(session.view.txns, isEmpty);
    },
  );

  test(
    'a later page in the same drain uses the latest method observation',
    () async {
      final session = LedgerSession(
        store: MemoryStore(),
        clock: FixedClock(),
        idGen: SeqIdGen(),
        deviceId: 'dev',
      );
      await session.load();
      final watcher = FakeWatcher(
        events: [
          paymentMethodEvent(),
          CapturedEvent(
            id: 'page-1',
            kind: CaptureKind.alipayPage,
            payload: '支付成功\n支付金额 89.90 元',
            occurredAt: t0.add(const Duration(seconds: 5)),
            meta: const {
              'package': 'com.taobao.taobao',
              'activity':
                  'com.alipay.android.msp.ui.views.MspContainerActivity',
            },
          ),
        ],
      );
      final trace = RecordingTrace();
      final useCase = CaptureEventsUseCase(
        session: session,
        registry: WatcherRegistry([watcher]),
        recognizers: legacyRecognitionRegistry(
          notify: parseNotifyEvent,
          sms: parseSmsEvent,
          page: parsePaymentPageEvent,
          method: parsePaymentMethodEvent,
        ),
        diagnostics: RecordingDiagnostics(),
        trace: trace,
      );

      await useCase();

      final txn = session.view.txns.single;
      expect(txn.accountId, 'acct:工商银行储蓄卡(5590)');
      expect(txn.accountInferred, isFalse);
      expect(
        trace.events.map((item) => item.event),
        containsAll([
          'capture.payment_method_observed',
          'capture.page_draft',
          'capture.payment_outcome',
        ]),
      );
      final draftTrace = trace.events.firstWhere(
        (item) => item.event == 'capture.page_draft',
      );
      expect(draftTrace.fields['accountHint'], '工商银行储蓄卡(5590)');
      expect(draftTrace.fields['accountInferred'], isFalse);
      expect(draftTrace.fields['methodHint'], '工商银行储蓄卡(5590)');
      expect(draftTrace.fields['amountCents'], 8990);
    },
  );

  test('取消付款清空收银台上识别的账户', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final watcher = FakeWatcher(
      events: [
        paymentMethodEvent(),
        CapturedEvent(
          id: 'cancel-1',
          kind: CaptureKind.alipayPage,
          payload: '支付已取消\n支付金额 89.90 元',
          occurredAt: t0.add(const Duration(seconds: 10)),
          meta: const {
            'package': 'com.taobao.taobao',
            'activity': 'com.alipay.android.msp.ui.views.MspContainerActivity',
            'pageKind': 'cancel',
          },
        ),
        CapturedEvent(
          id: 'page-1',
          kind: CaptureKind.alipayPage,
          payload: '支付成功\n支付金额 12.00 元',
          occurredAt: t0.add(const Duration(seconds: 20)),
          meta: const {
            'package': 'com.taobao.taobao',
            'activity': 'com.alipay.android.msp.ui.views.MspContainerActivity',
          },
        ),
      ],
    );
    final useCase = CaptureEventsUseCase(
      session: session,
      registry: WatcherRegistry([watcher]),
      recognizers: legacyRecognitionRegistry(
        notify: parseNotifyEvent,
        sms: parseSmsEvent,
        page: parsePaymentPageEvent,
        method: parsePaymentMethodEvent,
      ),
      diagnostics: RecordingDiagnostics(),
    );

    await useCase();

    final txn = session.view.txns.single;
    expect(txn.accountId, 'acct:支付宝余额');
    expect(txn.accountInferred, isTrue);
    final cancelled = session.evidence.parsedByRaw['raw:cancel-1'];
    expect(cancelled?.paymentOutcome?.outcome, PaymentOutcome.cancel);
    expect(cancelled?.drafts, isEmpty);
  });

  test('支付成功后消费掉识别的账户，不套用到下一笔', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final watcher = FakeWatcher(
      events: [
        paymentMethodEvent(),
        CapturedEvent(
          id: 'page-1',
          kind: CaptureKind.alipayPage,
          payload: '支付成功\n支付金额 89.90 元',
          occurredAt: t0.add(const Duration(seconds: 5)),
          meta: const {
            'package': 'com.taobao.taobao',
            'activity': 'com.alipay.android.msp.ui.views.MspContainerActivity',
          },
        ),
        CapturedEvent(
          id: 'page-2',
          kind: CaptureKind.alipayPage,
          payload: '支付成功\n支付金额 12.00 元',
          occurredAt: t0.add(const Duration(minutes: 5)),
          meta: const {
            'package': 'com.taobao.taobao',
            'activity': 'com.alipay.android.msp.ui.views.MspContainerActivity',
          },
        ),
      ],
    );
    final useCase = CaptureEventsUseCase(
      session: session,
      registry: WatcherRegistry([watcher]),
      recognizers: legacyRecognitionRegistry(
        notify: parseNotifyEvent,
        sms: parseSmsEvent,
        page: parsePaymentPageEvent,
        method: parsePaymentMethodEvent,
      ),
      diagnostics: RecordingDiagnostics(),
    );

    await useCase();

    final first = session.view.txns.firstWhere(
      (txn) => txn.amountCents == 8990,
    );
    final second = session.view.txns.firstWhere(
      (txn) => txn.amountCents == 1200,
    );
    expect(first.accountId, 'acct:工商银行储蓄卡(5590)');
    expect(first.accountInferred, isFalse);
    expect(second.accountId, 'acct:支付宝余额');
    expect(second.accountInferred, isTrue);
  });

  test('超过时间窗的付款方式不再补账户', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final watcher = FakeWatcher(
      events: [
        paymentMethodEvent(),
        CapturedEvent(
          id: 'page-1',
          kind: CaptureKind.alipayPage,
          payload: '支付成功\n支付金额 89.90 元',
          occurredAt: t0.add(const Duration(minutes: 31)),
          meta: const {
            'package': 'com.taobao.taobao',
            'activity': 'com.alipay.android.msp.ui.views.MspContainerActivity',
          },
        ),
      ],
    );
    final useCase = CaptureEventsUseCase(
      session: session,
      registry: WatcherRegistry([watcher]),
      recognizers: legacyRecognitionRegistry(
        notify: parseNotifyEvent,
        sms: parseSmsEvent,
        page: parsePaymentPageEvent,
        method: parsePaymentMethodEvent,
      ),
      diagnostics: RecordingDiagnostics(),
    );

    await useCase();

    final txn = session.view.txns.single;
    expect(txn.accountId, 'acct:支付宝余额');
    expect(txn.accountInferred, isTrue);
  });

  test('付款方式按账户名匹配到已有账户', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    await session.run((tx) async {
      for (final name in ['工商银行', '招商银行']) {
        tx.append(
          (id, now) => AccountClaimed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            accountId: 'acct:$name',
            name: name,
            type: AccountType.bankCard,
            openingBalanceCents: 0,
          ),
        );
      }
    });
    final watcher = FakeWatcher(
      events: [
        paymentMethodEvent(),
        CapturedEvent(
          id: 'page-1',
          kind: CaptureKind.alipayPage,
          payload: '支付成功\n支付金额 89.90 元',
          occurredAt: t0.add(const Duration(seconds: 5)),
          meta: const {
            'package': 'com.taobao.taobao',
            'activity': 'com.alipay.android.msp.ui.views.MspContainerActivity',
          },
        ),
      ],
    );

    await CaptureEventsUseCase(
      session: session,
      registry: WatcherRegistry([watcher]),
      recognizers: legacyRecognitionRegistry(
        notify: parseNotifyEvent,
        sms: parseSmsEvent,
        page: parsePaymentPageEvent,
        method: parsePaymentMethodEvent,
      ),
      diagnostics: RecordingDiagnostics(),
    )();

    final txn = session.view.txns.single;
    expect(txn.accountId, 'acct:工商银行');
    expect(txn.accountInferred, isFalse);
  });

  test('多个账户名同时命中时取最长的一个', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    await session.run((tx) async {
      for (final name in ['工商银行', '工商银行储蓄卡(5590)']) {
        tx.append(
          (id, now) => AccountClaimed(
            id: id,
            deviceId: tx.deviceId,
            recordedAt: now,
            accountId: 'acct:$name',
            name: name,
            type: AccountType.bankCard,
            openingBalanceCents: 0,
          ),
        );
      }
    });
    final watcher = FakeWatcher(
      events: [
        paymentMethodEvent(),
        CapturedEvent(
          id: 'page-1',
          kind: CaptureKind.alipayPage,
          payload: '支付成功\n支付金额 89.90 元',
          occurredAt: t0.add(const Duration(seconds: 5)),
          meta: const {
            'package': 'com.taobao.taobao',
            'activity': 'com.alipay.android.msp.ui.views.MspContainerActivity',
          },
        ),
      ],
    );

    await CaptureEventsUseCase(
      session: session,
      registry: WatcherRegistry([watcher]),
      recognizers: legacyRecognitionRegistry(
        notify: parseNotifyEvent,
        sms: parseSmsEvent,
        page: parsePaymentPageEvent,
        method: parsePaymentMethodEvent,
      ),
      diagnostics: RecordingDiagnostics(),
    )();

    final txn = session.view.txns.single;
    expect(txn.accountId, 'acct:工商银行储蓄卡(5590)');
    expect(txn.accountInferred, isFalse);
  });
}
