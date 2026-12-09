import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/model/payment_method.dart';
import 'package:flowledger/domain/parser/payment_page.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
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

final class FakeWatcher implements BillingWatcher {
  FakeWatcher({
    required this.events,
    required this.parser,
    this.parserVersion = 1,
  });

  @override
  TxnSource get source => TxnSource.page;

  @override
  final int parserVersion;

  @override
  final BillingEventParser parser;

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
    final result = parsePaymentMethodEvent(paymentMethodEvent());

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
    expect(draft.accountInferred, isTrue);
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
      final watcher = FakeWatcher(
        events: [paymentMethodEvent()],
        parser: parsePaymentMethodEvent,
      );
      final useCase = CaptureEventsUseCase(
        session: session,
        registry: WatcherRegistry([watcher]),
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
        parser: (event) => event.kind == CaptureKind.paymentMethod
            ? parsePaymentMethodEvent(event)
            : parsePaymentPageEvent(event),
      );
      final useCase = CaptureEventsUseCase(
        session: session,
        registry: WatcherRegistry([watcher]),
        diagnostics: RecordingDiagnostics(),
      );

      await useCase();

      final txn = session.view.txns.single;
      expect(txn.accountId, 'acct:工商银行储蓄卡(5590)');
      expect(txn.accountInferred, isTrue);
    },
  );
}
