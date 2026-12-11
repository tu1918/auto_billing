import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/rules/plan_match.dart';

FutureFlow futureRent({required int expectedCents, required DateTime at}) =>
    FutureFlow(
      spec: PlannedFlowSpec(
        id: 'future:rent',
        kind: PlanKind.expense,
        title: '房租',
        counterparty: '房东',
        amount: AmountPolicy.fixed(expectedCents),
        timingCertainty: TimingCertainty.fixed,
        commitment: CommitmentKind.committed,
        expectedAt: at,
      ),
      state: FutureFlowState.due,
    );

FutureFlow futureTransfer({required int expectedCents, required DateTime at}) =>
    FutureFlow(
      spec: PlannedFlowSpec(
        id: 'future:invest',
        kind: PlanKind.transfer,
        title: '定投',
        fromAccountId: 'acct:零钱',
        toAccountId: 'acct:基金',
        amount: AmountPolicy.fixed(expectedCents),
        timingCertainty: TimingCertainty.fixed,
        commitment: CommitmentKind.committed,
        expectedAt: at,
      ),
      state: FutureFlowState.due,
    );

Txn expense(String id, DateTime at, int amountCents) => Txn(
  id: id,
  accountId: 'acct:零钱',
  occurredAt: at,
  amountCents: amountCents,
  direction: Direction.outflow,
  counterparty: '房东',
  description: '房租',
  externalId: null,
  status: TxnStatus.ok,
  flow: FlowKind.expense,
  sources: const {TxnSource.manual},
  groupId: null,
  rawId: '',
  rowIndex: 0,
);

Txn transferLeg({
  required String id,
  required String accountId,
  required Direction direction,
  required int amountCents,
  required DateTime at,
  String? groupId,
}) => Txn(
  id: id,
  accountId: accountId,
  occurredAt: at,
  amountCents: amountCents,
  direction: direction,
  counterparty: '',
  description: '转账',
  externalId: null,
  status: TxnStatus.ok,
  flow: FlowKind.transfer,
  sources: const {TxnSource.manual},
  groupId: groupId,
  rawId: '',
  rowIndex: 0,
);

void main() {
  test('PMT-01 同金额同账户同方向两笔不自动选唯一候选', () {
    final flow = futureRent(expectedCents: 500000, at: DateTime(2026, 12, 5));
    final candidates = settlementCandidates(
      flow: flow,
      txns: [
        expense('a', DateTime(2026, 12, 5), 500000),
        expense('b', DateTime(2026, 12, 6), 500000),
      ],
      groups: const [],
    );
    expect(candidates, hasLength(2));
    expect(candidates.every((candidate) => candidate.sameAmount), isTrue);
  });

  test('PMT-02 四天外或差额过大不作为候选', () {
    final flow = futureRent(expectedCents: 500000, at: DateTime(2026, 12, 5));
    final candidates = settlementCandidates(
      flow: flow,
      txns: [
        expense('too-late', DateTime(2026, 12, 9), 500000),
        expense('too-different', DateTime(2026, 12, 5), 530000),
      ],
      groups: const [],
    );
    expect(candidates, isEmpty);
  });

  test('PMT-03 转移期次只匹配两端一致的转账组转出腿', () {
    final flow = futureTransfer(
      expectedCents: 200000,
      at: DateTime(2026, 12, 12),
    );
    final outLeg = transferLeg(
      id: 'leg:out',
      accountId: 'acct:零钱',
      direction: Direction.outflow,
      amountCents: 200000,
      at: DateTime(2026, 12, 12),
      groupId: 'group:1',
    );
    final inLeg = transferLeg(
      id: 'leg:in',
      accountId: 'acct:基金',
      direction: Direction.inflow,
      amountCents: 200000,
      at: DateTime(2026, 12, 12),
      groupId: 'group:1',
    );
    final groups = [
      TransferGroup(
        id: 'group:1',
        txnIds: ['leg:out', 'leg:in'],
        confidence: 1,
        fromAccountId: 'acct:零钱',
        toAccountId: 'acct:基金',
      ),
    ];

    // 两端一致的组：转出腿是候选，转入腿不是。
    final candidates = settlementCandidates(
      flow: flow,
      txns: [outLeg, inLeg],
      groups: groups,
    );
    expect(candidates, hasLength(1));
    expect(candidates.single.txn.id, 'leg:out');

    // 组的另一端不是计划的转入账户：不匹配。
    final wrongEnd = settlementCandidates(
      flow: flow,
      txns: [outLeg],
      groups: [
        TransferGroup(
          id: 'group:1',
          txnIds: ['leg:out', 'leg:in'],
          confidence: 1,
          fromAccountId: 'acct:零钱',
          toAccountId: 'acct:其他',
        ),
      ],
    );
    expect(wrongEnd, isEmpty);

    // 不在任何组里的普通转出流水：不是候选。
    final lone = settlementCandidates(
      flow: flow,
      txns: [
        transferLeg(
          id: 'leg:lone',
          accountId: 'acct:零钱',
          direction: Direction.outflow,
          amountCents: 200000,
          at: DateTime(2026, 12, 12),
        ),
      ],
      groups: const [],
    );
    expect(lone, isEmpty);
  });

  test('PMT-04 应付期次匹配出账流水，账户不一致不匹配', () {
    final flow = FutureFlow(
      spec: PlannedFlowSpec(
        id: 'future:mortgage',
        kind: PlanKind.payable,
        title: '房贷',
        accountId: 'acct:银行卡',
        advanceId: 'borrow:mortgage',
        amount: AmountPolicy.fixed(680000),
        timingCertainty: TimingCertainty.fixed,
        commitment: CommitmentKind.committed,
        expectedAt: DateTime(2026, 12, 15),
      ),
      state: FutureFlowState.due,
    );
    Txn debit(String id, String accountId, DateTime at) => Txn(
      id: id,
      accountId: accountId,
      occurredAt: at,
      amountCents: 680000,
      direction: Direction.outflow,
      counterparty: '银行',
      description: '扣款',
      externalId: null,
      status: TxnStatus.ok,
      flow: FlowKind.expense,
      sources: const {TxnSource.manual},
      groupId: null,
      rawId: '',
      rowIndex: 0,
    );

    final candidates = settlementCandidates(
      flow: flow,
      txns: [
        debit('right', 'acct:银行卡', DateTime(2026, 12, 15)),
        debit('wrong-account', 'acct:零钱', DateTime(2026, 12, 15)),
      ],
      groups: const [],
    );
    expect(candidates, hasLength(1));
    expect(candidates.single.txn.id, 'right');
  });
}
