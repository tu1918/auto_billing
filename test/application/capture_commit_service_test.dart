import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/capture/capture_commit_gateway.dart';
import 'package:flowledger/application/capture/capture_commit_service.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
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
}
