import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';

final now = DateTime(2026, 11, 10, 12);
final month = DateTime(2026, 11);

TxnDraft draft({
  required DateTime at,
  required int amount,
  Direction direction = Direction.outflow,
  String account = '零钱',
  String counterparty = '',
  String description = '',
  int row = 1,
}) => TxnDraft(
  accountHint: account,
  occurredAt: at,
  amountCents: amount,
  direction: direction,
  counterparty: counterparty,
  description: description,
  externalId: null,
  status: TxnStatus.ok,
  flowHint: FlowHint.none,
  rowIndex: row,
);

Parsed parsed(String rawId, List<TxnDraft> drafts) => Parsed(
  id: 'p-$rawId',
  deviceId: 'dev',
  recordedAt: now,
  rawId: rawId,
  parserVersion: 1,
  drafts: drafts,
  issues: const [],
);

Borrowed reimbursable({
  String id = 'adv',
  int amount = 10000,
  String from = 'acct:零钱',
  String? origin = 'txn:r1:1',
  bool settleToOrigin = true,
}) => Borrowed(
  id: id,
  deviceId: 'dev',
  recordedAt: now,
  fromAccountId: from,
  toAccountId: null,
  amountCents: amount,
  dueAt: DateTime(2026, 12, 10),
  reason: '差旅报销',
  advanceKind: AdvanceKind.reimbursement,
  originTxnId: origin,
  externalParty: '示例公司',
  settleToOrigin: settleToOrigin,
);

BorrowRepaid repaid({
  String id = 'repay',
  String borrowId = 'adv',
  int amount = 6000,
  String? txnId,
  DateTime? at,
}) => BorrowRepaid(
  id: id,
  deviceId: 'dev',
  recordedAt: at ?? DateTime(2026, 11, 20, 12),
  borrowId: borrowId,
  amountCents: amount,
  txnId: txnId,
  settledAt: at ?? DateTime(2026, 11, 20, 12),
);

void main() {
  test('A-01 报销垫付原始支出不计消费支出，但账户余额照减', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 10000,
            counterparty: '某酒店',
            description: '差旅住宿',
          ),
        ]),
        reimbursable(),
      ]),
    );

    final origin = view.txnsOf().single;
    expect(origin.advanceId, 'adv');
    expect(origin.advanceRole, AdvanceRole.origin);
    expect(origin.advanceState, AdvanceState.claimable);
    expect(origin.categoryPath, isNotNull);
    expect(view.expenseCents(month), 0);
    expect(view.expenseCents(month, basis: StatsBasis.cashFlow), 0);
    expect(view.poolCashFlow(month).claimLendingOutCents, 10000);
    expect(view.balancesCents['acct:零钱'], -10000);
    expect(view.fundsBalanceCents, -10000);
    expect(view.claimBalanceCents, 10000);
    expect(view.netWorthCents, 0);
    final claim = view.specialAccounts.single;
    expect(claim.id, 'advance:adv');
    expect(claim.displayName, '示例公司');
    expect(claim.kind, AccountKind.claim);
    expect(claim.balanceCents, 10000);
    expect(view.receivablesCents, 10000);
    expect(view.borrows.single.state, AdvanceState.claimable);
  });

  test('A-13 原始支出被删除后欠条降级为独立待收，不再报待确认', () {
    final origin = parsed('r1', [
      draft(
        at: DateTime(2026, 11, 9, 12),
        amount: 10000,
        counterparty: '某酒店',
        description: '差旅住宿',
      ),
    ]);
    final advance = reimbursable();
    final deleted = TxnDeleted(
      id: 'del-1',
      deviceId: 'dev',
      recordedAt: now,
      txnId: 'txn:r1:1',
    );

    List<PendingItem> issues(LedgerView view) => [
      for (final item in view.pending)
        if (item.kind == PendingKind.advanceIssue) item,
    ];

    final before = derive(fold([origin, advance]));
    expect(before.txnsOf().single.advanceRole, AdvanceRole.origin);
    expect(issues(before), isEmpty);

    // 常见操作：手输那条删掉，换成截图识别出来的真实流水。
    // 欠条不该因为来源没了就报异常，钱还是要收。
    final after = derive(fold([origin, advance, deleted]));
    expect(issues(after), isEmpty);
    final borrow = after.borrows.single;
    expect(borrow.originMissing, isTrue);
    expect(borrow.outstandingCents, 10000);
    expect(borrow.state, AdvanceState.claimable);
    expect(after.receivablesCents, 10000);

    // 撤销删除后关联自动接回，不需要补写任何 op。
    final restored = derive(
      fold([
        origin,
        advance,
        deleted,
        TxnRestored(
          id: 'res-1',
          deviceId: 'dev',
          recordedAt: now,
          txnId: 'txn:r1:1',
        ),
      ]),
    );
    expect(restored.borrows.single.originMissing, isFalse);
    expect(restored.txnsOf().single.advanceRole, AdvanceRole.origin);
    expect(issues(restored), isEmpty);
  });

  test('A-11 settleToOrigin=false：无关联流水收回时不补资金腿，余额不动', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 10000,
            description: '差旅住宿',
          ),
        ]),
        reimbursable(settleToOrigin: false),
        repaid(amount: 10000),
      ]),
    );

    final borrow = view.borrows.single;
    expect(borrow.settleToOrigin, false);
    expect(borrow.state, AdvanceState.settled);
    expect(view.receivablesCents, 0);
    // 原始支出还在，收回不再合成资金腿：欠条结清与账户余额解耦。
    expect(
      view.txnsOf().where((txn) => txn.advanceRole == AdvanceRole.settlement),
      isEmpty,
    );
    expect(view.balancesCents['acct:零钱'], -10000);
  });

  test('A-12 settleToOrigin=true：无关联流水收回仍补回原账户（旧行为）', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 10000,
            description: '差旅住宿',
          ),
        ]),
        reimbursable(settleToOrigin: true),
        repaid(amount: 10000),
      ]),
    );

    final settlement = view.txnsOf().singleWhere(
      (txn) => txn.advanceRole == AdvanceRole.settlement,
    );
    expect(settlement.accountId, 'acct:零钱');
    expect(view.balancesCents['acct:零钱'], 0);
  });

  test('A-02 标记待报销只是状态变化，不影响统计', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 10000,
            description: '差旅住宿',
          ),
        ]),
        reimbursable(),
        BorrowClaimed(
          id: 'claim',
          deviceId: 'dev',
          recordedAt: now,
          borrowId: 'adv',
        ),
      ]),
    );

    expect(view.borrows.single.state, AdvanceState.pending);
    expect(view.expenseCents(month), 0);
    expect(view.expenseCents(month, basis: StatsBasis.cashFlow), 0);
    expect(view.poolCashFlow(month).claimLendingOutCents, 10000);
  });

  test('A-03 部分收回：收回不计收入，未结金额减少', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 10000,
            description: '差旅住宿',
          ),
        ]),
        reimbursable(),
        repaid(amount: 6000),
      ]),
    );

    expect(view.borrows.single.state, AdvanceState.partiallySettled);
    expect(view.borrows.single.outstandingCents, 4000);
    expect(view.receivablesCents, 4000);
    expect(view.txnsOf(), hasLength(2));
    final settlement = view.txnsOf().singleWhere(
      (txn) => txn.advanceRole == AdvanceRole.settlement,
    );
    expect(settlement.flow, FlowKind.income);
    expect(settlement.amountCents, 6000);
    expect(view.incomeCents(month), 0);
    expect(view.incomeCents(month, basis: StatsBasis.cashFlow), 0);
    expect(view.poolCashFlow(month).claimCollectionInCents, 6000);
    expect(view.balancesCents['acct:零钱'], -4000);
    expect(view.claimBalanceCents, 4000);
    expect(view.netWorthCents, 0);
  });

  test('A-04 全部收回：状态结清，经济实质收支都为零', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 10000,
            description: '差旅住宿',
          ),
        ]),
        reimbursable(),
        repaid(id: 'repay-1', amount: 6000),
        repaid(id: 'repay-2', amount: 4000, at: DateTime(2026, 11, 25, 12)),
      ]),
    );

    expect(view.borrows.single.state, AdvanceState.settled);
    expect(view.borrows.single.outstandingCents, 0);
    expect(view.receivablesCents, 0);
    expect(view.incomeCents(month), 0);
    expect(view.expenseCents(month), 0);
    expect(view.incomeCents(month, basis: StatsBasis.cashFlow), 0);
    expect(view.expenseCents(month, basis: StatsBasis.cashFlow), 0);
    expect(view.poolCashFlow(month).claimLendingOutCents, 10000);
    expect(view.poolCashFlow(month).claimCollectionInCents, 10000);
    expect(view.balancesCents['acct:零钱'], 0);
  });

  test('A-05 部分收回后结束垫付：损失在结束月份确认，不改写原支出月份', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 10000,
            description: '差旅住宿',
          ),
        ]),
        reimbursable(),
        repaid(amount: 6000),
        BorrowWrittenOff(
          id: 'close',
          deviceId: 'dev',
          recordedAt: now,
          borrowId: 'adv',
          amountCents: 4000,
          occurredAt: DateTime(2026, 12, 3, 12),
        ),
      ]),
    );

    expect(view.borrows.single.state, AdvanceState.writtenOff);
    expect(view.borrows.single.outstandingCents, 0);
    expect(view.receivablesCents, 0);
    expect(view.expenseCents(DateTime(2026, 11)), 0);
    expect(view.expenseCents(DateTime(2026, 12)), 4000);
    expect(view.expenseCents(month, basis: StatsBasis.cashFlow), 0);
    expect(view.poolCashFlow(month).claimLendingOutCents, 10000);
    expect(view.incomeCents(month), 0);
    expect(view.incomeCents(month, basis: StatsBasis.cashFlow), 0);
    expect(view.poolCashFlow(month).claimCollectionInCents, 6000);
    expect(view.balancesCents['acct:零钱'], -4000);

    final origin = view.txnsOf().singleWhere(
      (txn) => txn.advanceRole == AdvanceRole.origin,
    );
    expect(origin.personalExpenseCents, 0);
    expect(origin.amountCents, 10000);
    expect(view.txnsOf(), hasLength(2));
    expect(
      view.txnsOf().where((txn) => txn.advanceRole == AdvanceRole.settlement),
      hasLength(1),
    );
  });

  test('A-05b 核销只确认扣除预计损失后的账面净值', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 10000,
            description: '差旅住宿',
          ),
        ]),
        reimbursable(),
        BorrowLossEstimated(
          id: 'loss',
          deviceId: 'dev',
          recordedAt: DateTime(2026, 11, 15, 12),
          borrowId: 'adv',
          estimatedLossCents: 1000,
        ),
        repaid(amount: 6000, at: DateTime(2026, 11, 20, 12)),
        BorrowWrittenOff(
          id: 'close',
          deviceId: 'dev',
          recordedAt: DateTime(2026, 12, 3, 12),
          borrowId: 'adv',
          amountCents: 4000,
          occurredAt: DateTime(2026, 12, 3, 12),
        ),
      ]),
    );

    expect(view.expenseCents(DateTime(2026, 11)), 0);
    expect(view.expenseCents(DateTime(2026, 12)), 3000);
  });

  test('A-06 取消内部补回要求后资金流转恢复为普通转移', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 10000,
            description: '差旅住宿',
          ),
        ]),
        reimbursable(),
        BorrowCancelled(
          id: 'cancel',
          deviceId: 'dev',
          recordedAt: now,
          borrowId: 'adv',
        ),
      ]),
    );

    expect(view.borrows.single.state, AdvanceState.cancelled);
    expect(view.borrows.single.outstandingCents, 0);
    expect(view.txnsOf().single.advanceRole, AdvanceRole.none);
    expect(view.expenseCents(month), 10000);
    expect(view.receivablesCents, 0);
  });

  test('A-07 关联真实收回流水时不重复生成虚拟流水', () {
    final view = derive(
      fold([
        parsed('r1', [
          draft(
            at: DateTime(2026, 11, 9, 12),
            amount: 10000,
            description: '差旅住宿',
          ),
          draft(
            at: DateTime(2026, 11, 20, 12),
            amount: 6000,
            direction: Direction.inflow,
            counterparty: '示例公司',
            description: '报销到账',
            row: 2,
          ),
        ]),
        reimbursable(),
        repaid(amount: 6000, txnId: 'txn:r1:2'),
      ]),
    );

    expect(view.txnsOf(), hasLength(2));
    final settlement = view.txnsOf().singleWhere(
      (txn) => txn.advanceRole == AdvanceRole.settlement,
    );
    expect(settlement.id, 'txn:r1:2');
    expect(view.incomeCents(month), 0);
    expect(view.incomeCents(month, basis: StatsBasis.cashFlow), 0);
    expect(view.poolCashFlow(month).claimCollectionInCents, 6000);
    expect(view.balancesCents['acct:零钱'], -4000);
  });

  test('A-08 内部需补回的资金流转仍不计收支，补回后结清', () {
    final view = derive(
      fold([
        Borrowed(
          id: 'internal',
          deviceId: 'dev',
          recordedAt: now,
          fromAccountId: 'acct:零钱',
          toAccountId: 'acct:银行卡',
          amountCents: 20000,
          dueAt: DateTime(2026, 12, 10),
          reason: '临时周转',
        ),
        BorrowRepaid(
          id: 'internal-repay',
          deviceId: 'dev',
          recordedAt: DateTime(2026, 11, 20),
          borrowId: 'internal',
          amountCents: 20000,
        ),
      ]),
    );

    expect(view.borrows.single.advanceKind, AdvanceKind.internalTransfer);
    expect(view.borrows.single.state, AdvanceState.settled);
    expect(view.incomeCents(month), 0);
    expect(view.expenseCents(month), 0);
    expect(view.borrowPositionsCents, isEmpty);
    expect(view.specialAccounts, isEmpty);
  });
}
