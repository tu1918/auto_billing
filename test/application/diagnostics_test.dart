import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/diagnostics/diagnostic_bundle.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';

final t0 = DateTime(2026, 11, 6, 13);

const cleanCsv = '交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注\n'
    '2026-11-05 12:00:00,商户消费,便利店,水,支出,¥12.00,零钱,支付成功,4200001234500001,,\n'
    '2026-11-05 13:00:00,商户消费,超市,水果,支出,¥8.00,零钱,支付成功,4200001234500002,,\n';

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

LedgerSession newSession() => LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );

void main() {
  test('坏行原文进包，卡号与验证码已遮蔽', () {
    final bundle = buildParseFailureBundle(
      text: File('test/fixtures/wechat_bad_row.csv').readAsStringSync(),
      source: BillSource.wechatCsv,
      batchId: 'batch:x',
      generatedAt: DateTime(2026, 11, 6, 13),
      fileSha256: 'deadbeef',
      fileBytes: 256,
      fileName: 'wechat_bad_row.csv',
      rows: 5,
      issues: const [
        ParseIssue(rowIndex: 16, field: '金额(元)', message: '金额无法解析'),
      ],
      rejected: false,
      rejectionReason: null,
      formatUnverified: false,
      seenColumns: const ['交易时间', '交易对方', '金额(元)', '支付方式'],
    )!;
    final json = bundle.toPrettyJson();
    expect(bundle.format, 'diag-1');
    expect(bundle.samples.single.rowIndex, 16);
    expect(json, contains('2026-11-05'));
    expect(json, isNot(contains('6222021234567890123')));
    expect(json, isNot(contains('123456')));
  });

  test('坏行超过 5 条只带前 5 条并计数', () {
    final issues = [
      for (var i = 1; i <= 7; i++)
        ParseIssue(rowIndex: i, field: '金额', message: '坏'),
    ];
    final bundle = buildParseFailureBundle(
      text: 'a\nb\nc\nd\ne\nf\ng\n',
      source: BillSource.wechatCsv,
      batchId: 'batch:x',
      generatedAt: t0,
      fileSha256: 'deadbeef',
      fileBytes: 14,
      fileName: null,
      rows: 7,
      issues: issues,
      rejected: true,
      rejectionReason: '坏行 7 / 7',
      formatUnverified: false,
    )!;
    expect(bundle.samples, hasLength(5));
    expect(bundle.samplesOmitted, 2);
  });

  test('格式漂移时报告带诊断包，含实际表头与缺失列', () async {
    final text = utf8
        .decode(File('test/fixtures/wechat_sample.csv').readAsBytesSync())
        .replaceFirst('当前状态,交易单号', '当前状态');
    final report = await ImportBillUseCase(
      session: newSession(),
      decode: decodeCsvBytes,
    )(
      bytes: utf8.encode(text),
      fileName: 'broken.csv',
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );
    expect(report.diagnostics, isNotNull);
    expect(report.diagnostics!.missingColumns, contains('交易单号'));
    expect(report.diagnostics!.seenColumns, isNotEmpty);
    expect(report.diagnostics!.formatUnverified, isTrue);
  });

  test('干净导入不产出诊断包', () async {
    final report = await ImportBillUseCase(
      session: newSession(),
      decode: decodeCsvBytes,
    )(
      bytes: utf8.encode(cleanCsv),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );
    expect(report.issues, 0);
    expect(report.diagnostics, isNull);
  });
}
