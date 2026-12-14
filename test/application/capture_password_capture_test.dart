import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/capture/watcher_parsers.dart';

import '../support/capture_test_support.dart';

import 'package:flowledger/application/capture/capture_commit_gateway.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/bill_passwords.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/bill_password_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/diagnostics.dart';

final t0 = DateTime(2026, 11, 15, 11);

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

final class MemoryBillPasswordStore implements BillPasswordStore {
  BillPasswordBook book = BillPasswordBook.empty();

  @override
  Future<BillPasswordBook> load() async => book;

  @override
  Future<void> save(BillPasswordBook next) async => book = next;
}

final class FakeWatcher implements BillingWatcher {
  FakeWatcher({required this.source, required this.events});

  @override
  final TxnSource source;

  final List<CapturedEvent> events;

  @override
  Future<WatcherStatus> status() async =>
      WatcherStatus(source: source, running: true, permissionGranted: true);

  @override
  Future<List<CapturedEvent>> drain() async => events;

  @override
  Future<void> ack() async {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> requestPermission() async {}
}

LedgerSession newSession() => LedgerSession(
  store: MemoryStore(),
  clock: FixedClock(),
  idGen: SeqIdGen(),
  deviceId: 'dev',
);

Future<CaptureCommit> runCapture(
  List<CapturedEvent> events,
  BillPasswords passwords, {
  NewBillPasswords? onNewPasswords,
}) async {
  final session = newSession();
  await session.load();
  final registry = WatcherRegistry([
    FakeWatcher(source: TxnSource.page, events: events),
  ]);
  return CaptureEventsUseCase(
    session: session,
    registry: registry,
    recognizers: legacyRecognitionRegistry(
      notify: parseNotifyEvent,
      sms: parseSmsEvent,
      page: parsePaymentPageEvent,
      method: parsePaymentMethodEvent,
    ),
    diagnostics: SilentDiagnostics(),
    passwords: passwords,
    onNewPasswords: onNewPasswords,
  )();
}

CapturedEvent pageEvent({
  required CaptureKind kind,
  required List<String> lines,
  Map<String, String> meta = const {},
  String id = 'e1',
}) => CapturedEvent(
  id: id,
  kind: kind,
  payload: lines.join('\n'),
  occurredAt: t0,
  meta: meta,
);

void main() {
  test('支付宝页面里读到解压码就进支付宝的桶', () async {
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    );

    final report = await runCapture([
      pageEvent(
        kind: CaptureKind.alipayPage,
        lines: ['服务消息', '您的账单已发送', '解压密码：123456'],
        meta: {'package': 'com.eg.android.AlipayGphone'},
      ),
    ], passwords);

    expect(passwords.book.codesFor(BillPasswordPlatform.alipay), ['123456']);
    // 原文照旧入库，不因为识别到码而丢掉这一页。
    expect(report.stored, 1);
  });

  test('微信页面里的码进微信的桶，不串到支付宝', () async {
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    );

    await runCapture([
      pageEvent(
        kind: CaptureKind.wechatPage,
        lines: ['微信支付', '解压密码', '654321'],
        meta: {'package': 'com.tencent.mm'},
      ),
    ], passwords);

    expect(passwords.book.codesFor(BillPasswordPlatform.wechat), ['654321']);
    expect(passwords.book.codesFor(BillPasswordPlatform.alipay), isEmpty);
  });

  test('普通支付页没有密码关键词时不乱记', () async {
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    );

    await runCapture([
      pageEvent(
        kind: CaptureKind.wechatPage,
        lines: ['微信支付', '付款成功', '¥ 12.00', '交易单号 4200001234'],
        meta: {'package': 'com.tencent.mm'},
      ),
    ], passwords);

    expect(passwords.book.codesFor(BillPasswordPlatform.wechat), isEmpty);
  });

  test('手动识别的整页文字只取码，不当成支付页解析', () async {
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    );

    final report = await runCapture([
      pageEvent(
        kind: CaptureKind.wechatPage,
        lines: ['微信支付', '付款成功', '¥ 12.00', '解压密码 035826'],
        meta: {'package': 'com.tencent.mm', 'passwordPage': 'true'},
      ),
    ], passwords);

    expect(passwords.book.codesFor(BillPasswordPlatform.wechat), ['035826']);
    // 手动识别的页面只用来取码：不进账本、不留原文，免得污染流水与解析记录。
    expect(report.newTxns, 0);
    expect(report.stored, 0);
  });

  test('识别到的申请时间跟着码一起存下来', () async {
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    );

    await runCapture([
      pageEvent(
        kind: CaptureKind.wechatPage,
        lines: ['账单流水文件发送成功', '申请时间 2026年11月8日 16:48:11', '解压密码 035826'],
        meta: {'package': 'com.tencent.mm', 'passwordPage': 'true'},
      ),
    ], passwords);

    expect(
      passwords.book.passwords.single.requestedAt,
      DateTime(2026, 11, 8, 16, 48, 11),
    );
  });

  test('只有新码触发自动解压回调，重复码不重复触发', () async {
    final passwords = BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    );
    final calls = <String>[];

    await runCapture(
      [
        pageEvent(
          id: 'e1',
          kind: CaptureKind.wechatPage,
          lines: ['解压密码 035826'],
          meta: {'package': 'com.tencent.mm', 'passwordPage': 'true'},
        ),
        pageEvent(
          id: 'e2',
          kind: CaptureKind.wechatPage,
          lines: ['解压密码 035826'],
          meta: {'package': 'com.tencent.mm', 'passwordPage': 'true'},
        ),
        pageEvent(
          id: 'e3',
          kind: CaptureKind.wechatPage,
          lines: ['解压密码 123456'],
          meta: {'package': 'com.tencent.mm', 'passwordPage': 'true'},
        ),
      ],
      passwords,
      onNewPasswords: (platform, codes) async {
        calls.add('${platform.name}:${codes.join(',')}');
      },
    );

    expect(calls, ['wechat:035826', 'wechat:123456']);
  });

  test('密码本为空时采集流程照常', () async {
    final report = await runCapture([
      pageEvent(kind: CaptureKind.page, lines: ['解压密码：123456']),
    ], BillPasswords(store: MemoryBillPasswordStore(), clock: FixedClock()));

    expect(report.stored, 1);
  });
}
