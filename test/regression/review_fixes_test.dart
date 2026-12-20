import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/evidence.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/parser/wechat_csv.dart';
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

LedgerSession newSession() => LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );

ImportBillUseCase useCaseFor(LedgerSession session) =>
    ImportBillUseCase(session: session, decode: decodeCsvBytes);

Future<ImportReportLike> importWechat(
  LedgerSession session,
  List<int> bytes, {
  String start = '2026-10-01',
  String end = '2026-11-30',
}) async {
  final report = await useCaseFor(session)(
    bytes: bytes,
    source: BillSource.wechatCsv,
    rangeStart: DateTime.parse(start),
    rangeEnd: DateTime.parse(end),
  );
  return ImportReportLike(
    newTxns: report.newTxns,
    merged: report.merged,
    rejected: report.rejected,
    formatUnverified: report.formatUnverified,
  );
}

final class ImportReportLike {
  const ImportReportLike({
    required this.newTxns,
    required this.merged,
    required this.rejected,
    required this.formatUnverified,
  });

  final int newTxns;
  final int merged;
  final bool rejected;
  final bool formatUnverified;
}

TxnDraft draft({
  required String account,
  required int amount,
  required Direction direction,
  String description = '商品',
  DateTime? at,
  int row = 0,
  TxnStatus status = TxnStatus.ok,
}) =>
    TxnDraft(
      accountHint: account,
      occurredAt: at ?? t0,
      amountCents: amount,
      direction: direction,
      counterparty: '',
      description: description,
      externalId: null,
      status: status,
      flowHint: FlowHint.none,
      rowIndex: row,
    );

Evidence evidenceWith(List<TxnDraft> drafts, {List<Op> extra = const []}) => fold([
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r1',
        parserVersion: 1,
        drafts: drafts,
        issues: const [],
      ),
      ...extra,
    ]);

void main() {
  test('C1 同一时间段的重导若账单变长，新流水不能丢', () async {
    final session = newSession();
    final four = File('test/fixtures/wechat_sample.csv').readAsBytesSync();
    final five = utf8.encode(
      '${utf8.decode(four)}2026-11-05 15:00:00,商户消费,新增商户,商品,支出,¥3.00,零钱,支付成功,4200001234567899,10099,\n',
    );

    await importWechat(session, four);
    final second = await importWechat(session, five);

    expect(second.newTxns, 1);
    expect(session.view.txnsOf(), hasLength(5));
  });

  test('C2a 同一账户内反向同额不配成转账', () {
    final view = derive(evidenceWith([
      draft(
        account: '微信零钱',
        amount: 1200,
        direction: Direction.inflow,
        at: DateTime(2026, 11, 5, 12, 0),
        row: 0,
      ),
      draft(
        account: '微信零钱',
        amount: 1200,
        direction: Direction.outflow,
        at: DateTime(2026, 11, 5, 12, 1),
        row: 1,
      ),
    ]));
    expect(view.groups, isEmpty);
  });

  test('C2b 跨账户反向同额但无关键词：不自动配对', () {
    final view = derive(evidenceWith([
      draft(
        account: '微信零钱',
        amount: 1200,
        direction: Direction.inflow,
        at: DateTime(2026, 11, 5, 12, 0),
        description: '朋友还钱',
        row: 0,
      ),
      draft(
        account: '招商银行储蓄卡(1234)',
        amount: 1200,
        direction: Direction.outflow,
        at: DateTime(2026, 11, 5, 12, 1),
        description: '买水',
        row: 1,
      ),
    ]));
    expect(view.groups, isEmpty);
    expect(
      view.pending.where((p) => p.kind == PendingKind.transferCandidate),
      isNotEmpty,
    );
  });

  test('I3 交易关闭的订单不计收支', () {
    final view = derive(evidenceWith([
      draft(
        account: '零钱',
        amount: 5000,
        direction: Direction.outflow,
        status: TxnStatus.closed,
        row: 0,
      ),
    ]));
    expect(view.expenseCents(DateTime(2026, 11)), 0);
  });

  test('I4 截断行产出 issue 而不是崩溃', () {
    final broken = '交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注\n'
        '2026-11-05 12:00:00,商户消费,某某,矿泉水,支出,¥12.00';
    final result = parseWechatCsv(broken);
    expect(result.drafts, isEmpty);
    expect(result.issues, hasLength(1));
  });

  test('I5 文件末尾的分隔线与导出时间行不算坏行', () {
    final text = '${File('test/fixtures/wechat_sample.csv').readAsStringSync()}'
        '----------------------------------------\n'
        '导出时间：[2026-11-06 10:00:00]\n';
    final result = parseWechatCsv(text);
    expect(result.issues, hasLength(1));
    expect(result.drafts, hasLength(4));
  });

  test('I8a 用户删除的流水不再出现', () {
    final evidence = evidenceWith(
      [draft(account: '零钱', amount: 1200, direction: Direction.outflow)],
      extra: [
        TxnDeleted(
          id: 'd1',
          deviceId: 'dev',
          recordedAt: t0,
          txnId: 'txn:r1:0',
        ),
      ],
    );
    expect(derive(evidence).txnsOf(), isEmpty);
  });

  test('I8b 用户确认的配对成为转账', () {
    final evidence = evidenceWith(
      [
        draft(
          account: '微信零钱',
          amount: 8800,
          direction: Direction.inflow,
          at: DateTime(2026, 11, 5, 12, 0),
          description: '朋友还钱',
          row: 0,
        ),
        draft(
          account: '招商银行储蓄卡(1234)',
          amount: 8800,
          direction: Direction.outflow,
          at: DateTime(2026, 11, 5, 12, 1),
          description: '买水',
          row: 1,
        ),
      ],
      extra: [
        TransferConfirmed(
          id: 'd1',
          deviceId: 'dev',
          recordedAt: t0,
          txnIds: const ['txn:r1:0', 'txn:r1:1'],
        ),
      ],
    );
    final view = derive(evidence);
    expect(view.groups, hasLength(1));
    expect(view.expenseCents(DateTime(2026, 11)), 0);
    expect(view.incomeCents(DateTime(2026, 11)), 0);
  });

  test('I8c 解析问题进入待处理', () {
    final evidence = fold([
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r1',
        parserVersion: 1,
        drafts: const [],
        issues: const [
          ParseIssue(rowIndex: 18, field: '金额(元)', message: '无法解析金额'),
        ],
      ),
    ]);
    expect(
      derive(evidence).pending.where((p) => p.kind == PendingKind.parseIssue),
      hasLength(1),
    );
  });

  test('I9 账户合并后认领信息不丢', () {
    final evidence = evidenceWith(
      [
        draft(
          account: '工商银行储蓄卡(1234)',
          amount: 1000,
          direction: Direction.inflow,
        ),
      ],
      extra: [
        AccountClaimed(
          id: 'c1',
          deviceId: 'dev',
          recordedAt: t0,
          accountId: 'acct:工行(1234)',
          name: '工资卡',
          type: AccountType.bankCard,
          openingBalanceCents: 10000,
        ),
        AccountMerged(
          id: 'm1',
          deviceId: 'dev',
          recordedAt: t0,
          fromAccountId: 'acct:工行(1234)',
          intoAccountId: 'acct:工商银行储蓄卡(1234)',
        ),
      ],
    );
    final account = derive(evidence).accounts.single;
    expect(account.claimed, isTrue);
    expect(account.openingBalanceCents, 10000);
    expect(account.displayName, '工资卡');
  });

  test('I10 已用真实样本核对过的解析器不再标出未核对', () async {
    final session = newSession();
    final report = await importWechat(
      session,
      File('test/fixtures/wechat_sample.csv').readAsBytesSync(),
    );
    expect(report.formatUnverified, isFalse);
  });

  test('I11 选错文件时返回可读拒绝而不是崩栈', () async {
    final session = newSession();
    final report = await useCaseFor(session)(
      bytes: const [0x50, 0x4B, 0x03, 0x04, 0x00, 0xFF, 0xFE],
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );
    expect(report.rejected, isTrue);
    expect(session.view.txnsOf(), isEmpty);
  });
}
