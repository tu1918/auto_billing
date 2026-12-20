import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
import 'package:flowledger/application/views/import_report.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/time_window.dart';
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

String wechatCsv(List<String> rows) => [
  '交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注',
  ...rows,
].join('\n');

String wechatRow({
  required String time,
  required String type,
  required String party,
  required String goods,
  required String direction,
  required String amount,
  required String pay,
  required String orderId,
  String status = '支付成功',
}) => '$time,$type,$party,$goods,$direction,$amount,$pay,$status,$orderId,,/';

/// 导入两行，让零钱与银行卡都成为已存在的账户；12 元那笔用于标资金转移。
Future<void> importForMark(LedgerSession session) async {
  await useCaseFor(session)(
    bytes: utf8.encode(
      wechatCsv([
        wechatRow(
          time: '2026-11-05 12:00:00',
          type: '商户消费',
          party: '某某便利店',
          goods: '矿泉水',
          direction: '支出',
          amount: '¥12.00',
          pay: '零钱',
          orderId: 'A',
        ),
        wechatRow(
          time: '2026-11-05 12:01:00',
          type: '商户消费',
          party: '某某超市',
          goods: '水果',
          direction: '支出',
          amount: '¥1.00',
          pay: '招商银行储蓄卡(1234)',
          orderId: 'B',
        ),
      ]),
    ),
    source: BillSource.wechatCsv,
    rangeStart: DateTime(2026, 11, 1),
    rangeEnd: DateTime(2026, 11, 30),
  );
}

Future<Txn> markTransfer(LedgerSession session) async {
  final txn = session.view.txnsOf().singleWhere(
    (item) => item.amountCents == 1200,
  );
  await EditTxnUseCase(session: session)(
    txnId: txn.id,
    flow: FlowKind.transfer,
    transferFromAccountId: 'acct:零钱',
    transferToAccountId: 'acct:招商银行储蓄卡(1234)',
    transferNeedsRepay: false,
  );
  return session.view.txnsOf().singleWhere((item) => item.id == txn.id);
}

Future<ImportReport> importCounterpart(
  LedgerSession session, {
  required String orderId,
}) => useCaseFor(session)(
  bytes: utf8.encode(
    wechatCsv([
      wechatRow(
        time: '2026-11-05 12:00:00',
        type: '转账',
        party: '招商银行',
        goods: '零钱提现',
        direction: '收入',
        amount: '¥12.00',
        pay: '招商银行储蓄卡(1234)',
        orderId: orderId,
        status: '已收款',
      ),
    ]),
  ),
  source: BillSource.wechatCsv,
  rangeStart: DateTime(2026, 11, 1),
  rangeEnd: DateTime(2026, 11, 30),
);

Future<void> addPageTxn(
  LedgerSession session, {
  required int amountCents,
  required DateTime at,
  String account = '零钱',
  bool accountInferred = false,
  String externalId = 'ORDER-1',
}) async {
  final draft = TxnDraft(
    accountHint: account,
    occurredAt: at,
    amountCents: amountCents,
    direction: Direction.outflow,
    counterparty: '便利店',
    description: '微信支付页面',
    externalId: externalId,
    status: TxnStatus.ok,
    flowHint: FlowHint.none,
    rowIndex: 0,
    layer: PaymentLayer.payment,
    // 支付成功页通常没有交易时间：用「事件在采集之前」的区间。
    timeWindow: TimeWindow(at.subtract(captureLag), at),
    accountInferred: accountInferred,
    channel: 'wechat',
  );
  await session.run((tx) async {
    tx.append(
      (id, now) => RawCaptured(
        id: 'raw:page:${draft.externalId}',
        deviceId: tx.deviceId,
        recordedAt: now,
        source: CaptureKind.wechatPage,
        payload: '',
        occurredAt: at,
        meta: const {},
      ),
    );
    tx.append(
      (id, now) => Parsed(
        id: id,
        deviceId: tx.deviceId,
        recordedAt: now,
        rawId: 'raw:page:${draft.externalId}',
        parserVersion: 1,
        drafts: [draft],
        issues: const [],
      ),
    );
  });
}

Future<void> addManualTxn(
  LedgerSession session, {
  required int amountCents,
  required DateTime at,
}) async {
  await session.run((tx) async {
    tx.append(
      (id, now) => TxnAdded(
        id: id,
        deviceId: tx.deviceId,
        recordedAt: now,
        accountHint: '零钱',
        occurredAt: at,
        amountCents: amountCents,
        direction: Direction.outflow,
        flow: FlowKind.expense,
        counterparty: '',
        description: '手记',
      ),
    );
  });
}

String singleRowCsv({
  required String time,
  required String amount,
  required String pay,
  required String orderId,
}) => wechatCsv([
  wechatRow(
    time: time,
    type: '商户消费',
    party: '某某便利店',
    goods: '矿泉水',
    direction: '支出',
    amount: amount,
    pay: pay,
    orderId: orderId,
  ),
]);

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
    expect(first.freshRows, hasLength(4));
    // 新增行带的 id 必须能在账本里找到，导入历史才能跳回流水页对账。
    final ids = {for (final txn in session.view.txnsOf()) txn.id};
    expect({for (final row in first.freshRows) row.txnId}, ids);
    expect(second.newTxns, 0);
    expect(second.merged, 4);
    expect(second.freshRows, isEmpty);
    expect(second.mergedRows, hasLength(4));
    expect({for (final row in second.mergedRows) row.txnId}, ids);
    expect(
      second.mergedRows.every((row) => row.keptSources.isNotEmpty),
      isTrue,
    );
    expect(session.view.txnsOf(), hasLength(4));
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
    expect(session.view.txnsOf(), isEmpty);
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
    expect(session.view.txnsOf(), isEmpty);
  });

  test('I-07 改成资金转移后，对侧同单号账单不再重复入库', () async {
    final session = newSession();
    await importForMark(session);
    final marked = await markTransfer(session);
    final mirror = session.view.txnsOf().singleWhere(
      (item) =>
          item.id != marked.id &&
          item.amountCents == 1200 &&
          item.accountId == 'acct:招商银行储蓄卡(1234)',
    );

    expect(mirror.externalId, 'A');
    expect(mirror.flow, FlowKind.transfer);
    expect(mirror.groupId, marked.groupId);
    expect(session.view.balancesCents['acct:零钱'], -1200);
    expect(
      session.view.balancesCents['acct:招商银行储蓄卡(1234)'],
      1100,
    );

    final report = await importCounterpart(session, orderId: 'A');

    expect(report.newTxns, 0);
    expect(report.merged, 1);
    expect(session.view.txnsOf(), hasLength(3));
    expect(session.view.expenseCents(DateTime(2026, 11)), 100);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);
    expect(
      session.view.balancesCents['acct:招商银行储蓄卡(1234)'],
      1100,
    );
  });

  test('I-08 对侧账单换了交易号，也按金额时间识别为同一笔', () async {
    final session = newSession();
    await importForMark(session);
    await markTransfer(session);

    final report = await importCounterpart(session, orderId: 'C');

    expect(report.newTxns, 0);
    expect(report.merged, 1);
    expect(session.view.txnsOf(), hasLength(3));
    expect(session.view.expenseCents(DateTime(2026, 11)), 100);
    expect(session.view.incomeCents(DateTime(2026, 11)), 0);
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

  test('I-09 页面同额同向落在紧窗内，导入时自动绑定', () async {
    final session = newSession();
    await addPageTxn(
      session,
      amountCents: 3000,
      at: DateTime(2026, 11, 5, 12, 0, 5),
    );

    final report = await useCaseFor(session)(
      bytes: utf8.encode(
        singleRowCsv(
          time: '2026-11-05 12:00:00',
          amount: '¥30.00',
          pay: '零钱',
          orderId: 'TXN-1',
        ),
      ),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );

    expect(report.merged, 1);
    expect(report.newTxns, 0);
    expect(report.pendingCount, 0);
    expect(session.view.txnsOf(), hasLength(1));
    expect(
      session.view.txnsOf().single.sources,
      {TxnSource.page, TxnSource.csv},
    );
    expect(session.evidence.batches.single.pendingRows, isEmpty);
  });

  test('I-10 页面时间偏晚但账户可信且唯一，绑定后用账单时间校准', () async {
    final session = newSession();
    await addPageTxn(
      session,
      amountCents: 3000,
      at: DateTime(2026, 11, 5, 12, 5),
    );

    await useCaseFor(session)(
      bytes: utf8.encode(
        singleRowCsv(
          time: '2026-11-05 12:00:00',
          amount: '¥30.00',
          pay: '零钱',
          orderId: 'TXN-1',
        ),
      ),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );

    expect(session.view.txnsOf(), hasLength(1));
    expect(session.view.txnsOf().single.occurredAt, DateTime(2026, 11, 5, 12, 0));
  });

  test('I-11 页面有多条同额候选时进待对账', () async {
    final session = newSession();
    await addPageTxn(
      session,
      amountCents: 3000,
      at: DateTime(2026, 11, 5, 12, 0, 5),
    );
    await addPageTxn(
      session,
      amountCents: 3000,
      at: DateTime(2026, 11, 5, 12, 5),
      externalId: 'ORDER-2',
    );

    final report = await useCaseFor(session)(
      bytes: utf8.encode(
        singleRowCsv(
          time: '2026-11-05 12:00:00',
          amount: '¥30.00',
          pay: '零钱',
          orderId: 'TXN-1',
        ),
      ),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );

    expect(report.merged, 0);
    expect(report.newTxns, 1);
    expect(report.pendingCount, 1);
    expect(session.view.txnsOf(), hasLength(3));
    expect(session.evidence.batches.single.pendingRows, hasLength(1));
  });

  test('I-12 两边显式账户不同时进待对账', () async {
    final session = newSession();
    await addPageTxn(
      session,
      amountCents: 3000,
      at: DateTime(2026, 11, 5, 12, 0, 5),
      account: '招商银行储蓄卡(1234)',
    );

    final report = await useCaseFor(session)(
      bytes: utf8.encode(
        singleRowCsv(
          time: '2026-11-05 12:00:00',
          amount: '¥30.00',
          pay: '零钱',
          orderId: 'TXN-1',
        ),
      ),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );

    expect(report.merged, 0);
    expect(report.pendingCount, 1);
    expect(session.view.txnsOf(), hasLength(2));
  });

  test('I-13 同额候选只来自账单时进待对账，不自动吞掉', () async {
    final session = newSession();
    await useCaseFor(session)(
      bytes: utf8.encode(
        singleRowCsv(
          time: '2026-11-05 12:00:00',
          amount: '¥30.00',
          pay: '零钱',
          orderId: 'A',
        ),
      ),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );

    final report = await useCaseFor(session)(
      bytes: utf8.encode(
        singleRowCsv(
          time: '2026-11-05 12:00:00',
          amount: '¥30.00',
          pay: '零钱',
          orderId: 'B',
        ),
      ),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );

    expect(report.merged, 0);
    expect(report.newTxns, 1);
    expect(report.pendingCount, 1);
    expect(session.view.txnsOf(), hasLength(2));
  });

  test('I-14 手记时间偏晚一天内且唯一，自动绑定', () async {
    final session = newSession();
    await addManualTxn(
      session,
      amountCents: 3000,
      at: DateTime(2026, 11, 6, 8, 0),
    );

    final report = await useCaseFor(session)(
      bytes: utf8.encode(
        singleRowCsv(
          time: '2026-11-05 12:00:00',
          amount: '¥30.00',
          pay: '零钱',
          orderId: 'TXN-1',
        ),
      ),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );

    expect(report.merged, 1);
    expect(report.newTxns, 0);
    expect(report.pendingCount, 0);
    expect(session.view.txnsOf(), hasLength(1));
  });

  test('I-15 页面时间偏晚且账户是推断：导入不绑定，派生层按区间合并', () async {
    final session = newSession();
    await addPageTxn(
      session,
      amountCents: 3000,
      at: DateTime(2026, 11, 5, 12, 5),
      accountInferred: true,
    );

    final report = await useCaseFor(session)(
      bytes: utf8.encode(
        singleRowCsv(
          time: '2026-11-05 12:00:00',
          amount: '¥30.00',
          pay: '零钱',
          orderId: 'TXN-1',
        ),
      ),
      source: BillSource.wechatCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );

    expect(report.merged, 0);
    expect(report.pendingCount, 1);
    expect(session.view.txnsOf(), hasLength(1));
    expect(
      session.view.txnsOf().single.sources,
      {TxnSource.page, TxnSource.csv},
    );
  });
}
