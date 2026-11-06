import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/evidence.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/rules/classify.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

Txn txn({
  required String account,
  required String description,
  required Direction direction,
  int amount = 1000,
  TxnStatus status = TxnStatus.ok,
}) =>
    Txn(
      id: 't',
      accountId: 'acct:$account',
      occurredAt: t0,
      amountCents: amount,
      direction: direction,
      counterparty: '',
      description: description,
      externalId: null,
      status: status,
      flow: FlowKind.expense,
      sources: const {TxnSource.csv},
      groupId: null,
      rawId: 'r',
      rowIndex: 0,
    );

TxnDraft draft({
  required String account,
  required int amount,
  required Direction direction,
  required String description,
}) =>
    TxnDraft(
      accountHint: account,
      occurredAt: t0,
      amountCents: amount,
      direction: direction,
      counterparty: '',
      description: description,
      externalId: null,
      status: TxnStatus.ok,
      flowHint: FlowHint.none,
      rowIndex: 0,
    );

void main() {
  test('C-01 余额转余额宝是转账', () {
    expect(
      classify(txn(
        account: '支付宝余额',
        description: '余额宝-单笔转入',
        direction: Direction.outflow,
      )),
      FlowKind.transfer,
    );
  });

  test('C-02 收益是收入', () {
    expect(
      classify(txn(
        account: '余额宝',
        description: '余额宝-收益发放',
        direction: Direction.inflow,
      )),
      FlowKind.yieldIncome,
    );
  });

  test('C-03 基金申购是投资转出', () {
    expect(
      classify(txn(
        account: '余额宝',
        description: '基金申购',
        direction: Direction.outflow,
      )),
      FlowKind.investmentOut,
    );
  });

  test('C-04 基金赎回是投资转入', () {
    expect(
      classify(txn(
        account: '招商银行储蓄卡(1234)',
        description: '基金赎回',
        direction: Direction.inflow,
      )),
      FlowKind.investmentIn,
    );
  });

  test('C-05 普通消费', () {
    expect(
      classify(txn(account: '零钱', description: '矿泉水', direction: Direction.outflow)),
      FlowKind.expense,
    );
  });

  test('C-06 「转账」不是关键词', () {
    expect(
      classify(txn(account: '零钱', description: '转账备注', direction: Direction.inflow)),
      FlowKind.income,
    );
  });

  test('C-07 账单整份：退款不计支出，理财不动收支', () {
    final evidence = fold([
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r1',
        parserVersion: 1,
        drafts: [
          draft(account: '零钱', amount: 1200, direction: Direction.outflow, description: '矿泉水'),
          draft(account: '招商银行储蓄卡(1234)', amount: 8850, direction: Direction.outflow, description: '水果'),
          draft(account: '零钱', amount: 20000, direction: Direction.inflow, description: '转账备注'),
        ],
        issues: const [],
      ),
      Parsed(
        id: 'p2',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r2',
        parserVersion: 1,
        drafts: [
          TxnDraft(
            accountHint: '零钱',
            occurredAt: t0,
            amountCents: 4500,
            direction: Direction.outflow,
            counterparty: '书店',
            description: '图书',
            externalId: null,
            status: TxnStatus.refunded,
            flowHint: FlowHint.none,
            rowIndex: 1,
          ),
        ],
        issues: const [],
      ),
    ]);
    final view = derive(evidence);
    expect(view.expenseCents(DateTime(2026, 11)), 10050);
    expect(view.incomeCents(DateTime(2026, 11)), 20000);
  });

  test('C-08 净投入只算转入与申赎，不含收益', () {
    final evidence = fold([
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r1',
        parserVersion: 1,
        drafts: [
          draft(account: '余额宝', amount: 2000, direction: Direction.inflow, description: '余额宝-自动转入'),
          draft(account: '余额宝', amount: 1000, direction: Direction.outflow, description: '基金申购'),
          draft(account: '余额宝', amount: 3, direction: Direction.inflow, description: '余额宝-收益发放'),
        ],
        issues: const [],
      ),
    ]);
    final view = derive(evidence);
    expect(view.netInvestedCents['acct:余额宝'], 1000);
  });
}
