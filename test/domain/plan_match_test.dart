import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/rules/plan_match.dart';

FutureFlow futureRent({required int expectedCents, required DateTime at}) =>
    FutureFlow(
      spec: PlannedFlowSpec(
        id: 'future:rent',
        direction: PlanDirection.outflow,
        title: '房租',
        counterparty: '房东',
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

void main() {
  test('PMT-01 同金额同账户同方向两笔不自动选唯一候选', () {
    final flow = futureRent(expectedCents: 500000, at: DateTime(2026, 12, 5));
    final candidates = settlementCandidates(
      flow: flow,
      txns: [
        expense('a', DateTime(2026, 12, 5), 500000),
        expense('b', DateTime(2026, 12, 6), 500000),
      ],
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
    );
    expect(candidates, isEmpty);
  });
}
