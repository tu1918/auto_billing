import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/rules/pairing.dart';

final t0 = DateTime(2026, 11, 5, 12, 0);

Txn txn({
  required String id,
  required String account,
  required int amount,
  required Direction direction,
  required DateTime at,
  String description = '',
  String? externalId,
}) =>
    Txn(
      id: id,
      accountId: 'acct:$account',
      occurredAt: at,
      amountCents: amount,
      direction: direction,
      counterparty: '',
      description: description,
      externalId: externalId,
      status: TxnStatus.ok,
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
  test('P-01 唯一候选且有关键词：自动配对为转账', () {
    final result = pairTransfers([
      txn(
        id: 'a',
        account: '微信零钱',
        amount: 10000,
        direction: Direction.outflow,
        at: t0,
        description: '提现',
      ),
      txn(
        id: 'b',
        account: '招商银行储蓄卡(1234)',
        amount: 10000,
        direction: Direction.inflow,
        at: t0.add(const Duration(minutes: 2)),
        description: '微信零钱提现',
      ),
    ], const DerivationConfig());

    expect(result.groups, hasLength(1));
    expect(result.groups.single.confidence, 0.9);
    expect(result.groups.single.txnIds, hasLength(2));
  });

  test('P-02 同额两个候选：不猜，转待确认', () {
    final result = pairTransfers([
      txn(id: 'a', account: '微信零钱', amount: 10000, direction: Direction.outflow, at: t0),
      txn(
        id: 'b',
        account: '招商银行储蓄卡(1234)',
        amount: 10000,
        direction: Direction.inflow,
        at: t0.add(const Duration(minutes: 1)),
      ),
      txn(
        id: 'c',
        account: '工商银行储蓄卡(5678)',
        amount: 10000,
        direction: Direction.inflow,
        at: t0.add(const Duration(minutes: 2)),
      ),
    ], const DerivationConfig());

    expect(result.groups, isEmpty);
    expect(
      result.pending.where((p) => p.kind == PendingKind.transferCandidate),
      hasLength(2),
    );
  });

  test('P-03 同额同向的两笔独立支出不配对', () {
    final result = pairTransfers([
      txn(id: 'a', account: '微信零钱', amount: 1200, direction: Direction.outflow, at: t0),
      txn(
        id: 'b',
        account: '招商银行储蓄卡(1234)',
        amount: 1200,
        direction: Direction.outflow,
        at: t0,
      ),
    ], const DerivationConfig());

    expect(result.groups, isEmpty);
    expect(result.pending, isEmpty);
  });

  test('P-04 还款类放宽到两小时', () {
    final result = pairTransfers([
      txn(
        id: 'a',
        account: '招商银行储蓄卡(1234)',
        amount: 30000,
        direction: Direction.outflow,
        at: t0,
        description: '花呗还款',
      ),
      txn(
        id: 'b',
        account: '花呗',
        amount: 30000,
        direction: Direction.inflow,
        at: t0.add(const Duration(minutes: 90)),
        description: '花呗还款',
      ),
    ], const DerivationConfig());

    expect(result.groups, hasLength(1));
    expect(result.groups.single.confidence, 0.9);
  });

  test('P-05 组不变量：至少两条、金额相等、方向相反', () {
    final input = [
      txn(
        id: 'a',
        account: '微信零钱',
        amount: 10000,
        direction: Direction.outflow,
        at: t0,
        description: '提现',
      ),
      txn(
        id: 'b',
        account: '招商银行储蓄卡(1234)',
        amount: 10000,
        direction: Direction.inflow,
        at: t0.add(const Duration(minutes: 2)),
      ),
    ];
    final byId = {for (final item in input) item.id: item};
    final result = pairTransfers(input, const DerivationConfig());

    for (final group in result.groups) {
      expect(group.txnIds.length, greaterThanOrEqualTo(2));
      final members = group.txnIds.map((id) => byId[id]!).toList();
      expect(members.map((m) => m.amountCents).toSet(), hasLength(1));
      expect(members.where((m) => m.direction == Direction.outflow), hasLength(1));
      expect(members.where((m) => m.direction == Direction.inflow), hasLength(1));
    }
  });

  test('P-06 超出窗口不配对', () {
    final result = pairTransfers([
      txn(
        id: 'a',
        account: '微信零钱',
        amount: 10000,
        direction: Direction.outflow,
        at: t0,
      ),
      txn(
        id: 'b',
        account: '招商银行储蓄卡(1234)',
        amount: 10000,
        direction: Direction.inflow,
        at: t0.add(const Duration(minutes: 11)),
      ),
    ], const DerivationConfig());

    expect(result.groups, isEmpty);
  });

  test('P-07 配对后的两条不计入当日收支', () {
    final evidence = fold([
      Parsed(
        id: 'p1',
        deviceId: 'dev',
        recordedAt: t0,
        rawId: 'r1',
        parserVersion: 1,
        drafts: [
          draft(
            account: '微信零钱',
            amount: 10000,
            direction: Direction.outflow,
            description: '提现',
          ),
          draft(
            account: '招商银行储蓄卡(1234)',
            amount: 10000,
            direction: Direction.inflow,
            description: '微信零钱提现',
          ),
        ],
        issues: const [],
      ),
    ]);
    final view = derive(evidence);
    expect(view.groups, hasLength(1));
    expect(view.expenseCents(DateTime(2026, 11)), 0);
    expect(view.incomeCents(DateTime(2026, 11)), 0);
  });

  test('P-13 同单号反向同额直接成组，不看时间窗与关键词', () {
    final result = pairTransfers([
      txn(
        id: 'out-1',
        account: '支付宝余额',
        amount: 20000,
        direction: Direction.outflow,
        at: t0,
        externalId: 'T1',
      ),
      txn(
        id: 'in-1',
        account: '小荷包',
        amount: 20000,
        direction: Direction.inflow,
        at: t0.add(const Duration(days: 2)),
        externalId: 'T1',
      ),
    ], const DerivationConfig());

    expect(result.groups, hasLength(1));
    expect(result.groups.single.txnIds, ['in-1', 'out-1']);
    expect(result.groups.single.confidence, 1);
    expect(result.pending, isEmpty);
  });
}
