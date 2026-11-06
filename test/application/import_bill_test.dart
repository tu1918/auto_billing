import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

List<int> wechatFixture() =>
    File('test/fixtures/wechat_sample.csv').readAsBytesSync();

String makeCsv({required int total, required int bad}) {
  final lines = [
    '交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注',
  ];
  for (var i = 0; i < total; i++) {
    final amount = i < bad ? '--' : '1.00';
    lines.add(
      '2026-11-05 12:00:00,商户消费,商户$i,商品,支出,$amount,零钱,支付成功,42000000$i,,',
    );
  }
  return lines.join('\n');
}

ImportBillUseCase useCaseFor(LedgerSession session, {bool firstRun = false}) =>
    ImportBillUseCase(
        session: session,
        decode: decodeCsvBytes,
        firstRun: firstRun,
      );

LedgerSession newSession() => LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );

void main() {
  test('I-01 同一份账单导入两次不产生重复', () async {
    final session = newSession();
    final useCase = useCaseFor(session);
    final first = await useCase(
      bytes: wechatFixture(),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 10, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );
    final second = await useCase(
      bytes: wechatFixture(),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 10, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );
    expect(first.newTxns, 4);
    expect(second.newTxns, 0);
    expect(second.merged, 4);
    expect(session.view.txns, hasLength(4));
  });

  test('I-02 200 行 21 行坏：日常接受，首次回填拒绝', () async {
    final bytes = utf8.encode(makeCsv(total: 200, bad: 21));
    final daily = useCaseFor(newSession());
    final firstRun = useCaseFor(newSession(), firstRun: true);

    final dailyReport = await daily(
      bytes: bytes,
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );
    final firstRunReport = await firstRun(
      bytes: bytes,
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );

    expect(dailyReport.rejected, isFalse);
    expect(firstRunReport.rejected, isTrue);
  });

  test('I-03 10 行 3 行坏：日常拒绝，首次回填接受', () async {
    final bytes = utf8.encode(makeCsv(total: 10, bad: 3));
    final daily = useCaseFor(newSession());
    final firstRun = useCaseFor(newSession(), firstRun: true);

    final dailyReport = await daily(
      bytes: bytes,
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );
    final firstRunReport = await firstRun(
      bytes: bytes,
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );

    expect(dailyReport.rejected, isTrue);
    expect(dailyReport.rejectionReason, contains('坏行'));
    expect(firstRunReport.rejected, isFalse);
  });

  test('I-04 被拒的批次留下记录，且不写入流水', () async {
    final session = newSession();
    final report = await useCaseFor(session)(
      bytes: utf8.encode(makeCsv(total: 10, bad: 3)),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );
    expect(report.rejected, isTrue);
    expect(session.evidence.batches, hasLength(1));
    expect(session.evidence.batches.single.rejectedReason, isNotNull);
    expect(session.view.txns, isEmpty);
  });

  test('I-05 表头缺列时报出缺失列名', () async {
    final text = utf8
        .decode(wechatFixture())
        .replaceFirst('当前状态,交易单号', '当前状态');
    final session = newSession();
    final report = await useCaseFor(session)(
      bytes: utf8.encode(text),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );
    expect(report.rejected, isTrue);
    expect(report.rejectionReason, contains('交易单号'));
    expect(session.view.txns, isEmpty);
  });

  test('I-06 坏行以结构化形式回到报告里', () async {
    final session = newSession();
    final report = await useCaseFor(session)(
      bytes: wechatFixture(),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 10, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );
    expect(report.issues, 1);
    expect(report.issueList.single.field, '金额(元)');
  });
}
