import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/planning_view.dart';

final t0 = DateTime(2026, 12, 1, 12);

Borrow externalReceivable({
  String id = 'r1',
  DateTime? due,
  int repaid = 0,
  bool cancelled = false,
}) => Borrow(
  id: id,
  fromAccountId: 'acct:cash',
  toAccountId: null,
  amountCents: 30000,
  borrowedAt: t0,
  dueAt: due,
  reason: '借出',
  repaidCents: repaid,
  advanceKind: AdvanceKind.loan,
  externalParty: '小明',
  cancelled: cancelled,
);

Borrow payable({String id = 'p1', DateTime? due}) => Borrow(
  id: id,
  fromAccountId: null,
  toAccountId: 'acct:cash',
  amountCents: 20000,
  borrowedAt: t0,
  dueAt: due,
  reason: '借入',
  repaidCents: 0,
  advanceKind: AdvanceKind.debt,
  externalParty: '老王',
);

PlannedFlowSpec occurrence({String advanceId = 'r1', DateTime? at}) =>
    PlannedFlowSpec(
      id: 'plan:$advanceId:1',
      kind: PlanKind.receivable,
      title: '归还',
      amount: AmountPolicy.fixed(10000),
      timingCertainty: TimingCertainty.fixed,
      commitment: CommitmentKind.committed,
      advanceId: advanceId,
      expectedAt: at,
    );

void main() {
  test('U-01 没到期日、没挂期次的未结往来进未排期桶', () {
    const planning = PlanningView(rules: [], flows: []);
    final result = planning.unscheduledBorrows([
      externalReceivable(),
      payable(),
    ]);
    expect(result.map((borrow) => borrow.id), ['r1', 'p1']);
  });

  test('U-02 有到期日的往来不进未排期桶', () {
    const planning = PlanningView(rules: [], flows: []);
    final result = planning.unscheduledBorrows([
      externalReceivable(due: DateTime(2026, 12, 20)),
      payable(due: DateTime(2026, 12, 25)),
    ]);
    expect(result, isEmpty);
  });

  test('U-03 挂了未结期次的往来不进未排期桶（期次已在规划里）', () {
    final planning = PlanningView(
      rules: const [],
      flows: [
        FutureFlow(
          spec: occurrence(at: DateTime(2026, 12, 20)),
          state: FutureFlowState.planned,
        ),
      ],
    );
    expect(planning.unscheduledBorrows([externalReceivable()]), isEmpty);
  });

  test('U-04 挂了日期未定期次的往来也不进未排期桶', () {
    final planning = PlanningView(
      rules: const [],
      flows: [FutureFlow(spec: occurrence(), state: FutureFlowState.planned)],
    );
    expect(planning.unscheduledBorrows([externalReceivable()]), isEmpty);
  });

  test('U-05 已结清 / 已取消 / 部分收回的往来不进未排期桶', () {
    const planning = PlanningView(rules: [], flows: []);
    final result = planning.unscheduledBorrows([
      externalReceivable(id: 'done', repaid: 30000),
      externalReceivable(id: 'cancelled', cancelled: true),
    ]);
    expect(result, isEmpty);
  });

  test('U-06 内部往来不进未排期桶', () {
    const planning = PlanningView(rules: [], flows: []);
    final internal = Borrow(
      id: 'transfer:t1',
      fromAccountId: 'acct:a',
      toAccountId: 'acct:b',
      amountCents: 5000,
      borrowedAt: t0,
      dueAt: null,
      reason: '资金转移',
      repaidCents: 0,
      advanceKind: AdvanceKind.internalTransfer,
    );
    expect(planning.unscheduledBorrows([internal]), isEmpty);
  });
}
