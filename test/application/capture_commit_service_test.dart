import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/capture/capture_commit_gateway.dart';
import 'package:flowledger/application/capture/capture_commit_service.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/parser/csv_result.dart';
import 'package:flowledger/domain/parser/payment_page.dart';
import 'package:flowledger/domain/parser/sms.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ports/billing_watcher.dart';
import 'package:flowledger/ports/diagnostics.dart';

final _at = DateTime(2026, 11, 9, 10, 30);

final class _FixedClock implements Clock {
  @override
  DateTime now() => _at;
}

final class _SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class _SilentDiagnostics implements Diagnostics {
  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

final class _RecordingDiagnostics implements Diagnostics {
  final events = <String>[];

  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {
    events.add(event);
  }

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics.json');
}

/// 2026-12-21 真机上重复提交过两次的支付宝账单详情页（抖音 -354.00）。
const _alipayDetailPayload =
    '账单详情\n'
    '抖音电商商家\n'
    '-354.00\n'
    '交易成功\n'
    '支付时间\n'
    '2026-12-02 18:09:36\n'
    '付款方式\n'
    '花呗\n'
    '收款方全称\n'
    '上海格物致品网络科技有限公司';

CsvParseResult _parseAlipayDetail() => parsePaymentPage(
  PaymentPageText(
    packageName: 'ios.manual',
    activity: 'ios.shortcut',
    lines: _alipayDetailPayload.split('\n'),
    manualRecognition: true,
    sourceHint: '支付宝',
  ),
  recordedAt: _at,
);

CapturedEvent _alipayDetailEvent(String id) => CapturedEvent(
  id: id,
  kind: CaptureKind.page,
  payload: _alipayDetailPayload,
  occurredAt: _at,
  meta: const {'package': 'ios.manual', 'manual': 'true', 'sourceHint': '支付宝'},
);

void main() {
  test('业务提交入口只写一次 raw 和 parsed 并返回新增流水', () async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _FixedClock(),
      idGen: _SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final service = CaptureCommitService(
      session: session,
      diagnostics: _SilentDiagnostics(),
    );
    final event = CapturedEvent(
      id: 'sms-1',
      kind: CaptureKind.bankSms,
      payload: '【招商银行】您账户尾号1234于11月09日10:30支出12.00元，余额1000.00元',
      occurredAt: _at,
    );
    final result = parseSmsEvent(event);

    final commit = await service.submit(
      CaptureSubmission([
        RecognizedCapture(
          event: event,
          source: TxnSource.sms,
          recognizerId: 'sms',
          parserVersion: smsParserVersion,
          result: result,
        ),
      ]),
    );

    expect(commit.stored, 1);
    expect(commit.drafts, 1);
    expect(commit.newTxnIds, hasLength(1));
    expect(session.evidence.raws, hasLength(1));
    expect(session.evidence.parsedByRaw, hasLength(1));
  });

  test('同一笔重复截图识别时报告合并进了哪条已有流水', () async {
    final diagnostics = _RecordingDiagnostics();
    final session = LedgerSession(
      store: MemoryStore(),
      clock: _FixedClock(),
      idGen: _SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final service = CaptureCommitService(
      session: session,
      diagnostics: diagnostics,
    );

    RecognizedCapture capture(String id) => RecognizedCapture(
      event: _alipayDetailEvent(id),
      source: TxnSource.page,
      recognizerId: 'page',
      parserVersion: paymentPageParserVersion,
      result: _parseAlipayDetail(),
    );

    final first = await service.submit(CaptureSubmission([capture('page-1')]));
    expect(first.newTxnIds, hasLength(1));
    expect(first.mergedIntoExistingIds, isEmpty);

    // 同一张页面再提交两次（真机上是 07:17:35 与 07:17:54 两次快捷指令）：
    // 证据照存，但不新增流水，也不该被当成「截图未识别」。
    final second = await service.submit(CaptureSubmission([capture('page-2')]));
    expect(second.stored, 1);
    expect(second.drafts, 1);
    expect(second.skipped, 0);
    expect(second.newTxnIds, isEmpty);
    expect(second.mergedIntoExistingIds, first.newTxnIds);
    expect(session.view.txnsOf(), hasLength(1));
    expect(diagnostics.events, contains('capture.draft_merged'));

    final third = await service.submit(CaptureSubmission([capture('page-3')]));
    expect(third.newTxnIds, isEmpty);
    expect(third.mergedIntoExistingIds, first.newTxnIds);
    expect(session.view.txnsOf(), hasLength(1));
  });
}
