// test/domain/plan_view_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/derive_plan.dart';
import 'package:flowledger/domain/derive_planning.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan.dart';
import 'package:flowledger/domain/model/planning.dart';

final now = DateTime(2026, 11, 22, 12);

/// 走真实链路产生一条支出流水：raw → parsed → derive。
List<Op> _expense(
  String id,
  int cents,
  DateTime at, {
  String counterparty = '商户',
}) => [
  RawCaptured(
    id: 'raw-$id',
    deviceId: 'dev',
    recordedAt: now,
    source: CaptureKind.csvWechat,
    payload: '$counterparty,$cents',
    occurredAt: at,
    meta: const {},
  ),
  Parsed(
    id: 'parsed-$id',
    deviceId: 'dev',
    recordedAt: now,
    rawId: 'raw-$id',
    parserVersion: 1,
    drafts: [
      TxnDraft(
        accountHint: '零钱',
        occurredAt: at,
        amountCents: cents,
        direction: Direction.outflow,
        counterparty: counterparty,
        description: '支出',
        externalId: id,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 0,
      ),
    ],
    issues: const [],
  ),
];

PlannedFlowSpec spec(
  String id,
  int cents,
  DateTime at, {
  PlanKind kind = PlanKind.expense,
  String? advanceId,
  int? principalCents,
}) => PlannedFlowSpec(
  id: id,
  kind: kind,
  title: id,
  amount: AmountPolicy.fixed(cents),
  timingCertainty: TimingCertainty.fixed,
  commitment: CommitmentKind.committed,
  expectedAt: at,
  advanceId: advanceId,
  principalCents: principalCents,
);

void main() {
  test('PLV-01 S1 支出上限规划：统计已花与未结，没填上限时自底向上汇总', () {
    final ops = <Op>[
      PlanCreated(
        id: 'trip',
        deviceId: 'dev',
        recordedAt: now,
        planId: 'trip',
        spec: PlanSpec(
          title: '日本旅行',
          startAt: DateTime(2027, 1, 20),
          endAt: DateTime(2027, 1, 27),
          targetCents: 2000000,
          targetDirection: PlanTargetDirection.outflow,
        ),
      ),
      FutureFlowAdded(
        id: 'f1',
        deviceId: 'dev',
        recordedAt: now,
        spec: spec('f1', 300000, DateTime(2027, 1, 20)),
        planId: 'trip',
      ),
      FutureFlowAdded(
        id: 'f2',
        deviceId: 'dev',
        recordedAt: now,
        spec: spec('f2', 400000, DateTime(2027, 1, 22)),
        planId: 'trip',
      ),
      FutureFlowSettlementLinked(
        id: 'link',
        deviceId: 'dev',
        recordedAt: now,
        futureFlowId: 'f1',
        txnId: 'txn:f1',
        amountCents: 300000,
      ),
    ];
    final evidence = fold(ops);
    final view = derivePlanView(
      ledger: derive(evidence),
      planning: derivePlanning(evidence, now: now),
      now: now,
    );
    final s = view.summaryById('trip')!;
    expect(s.phase, PlanPhase.upcoming);
    expect(s.settled.outCents, 300000);
    expect(s.openOutCents, 400000);
    expect(s.totalOutCents, 700000);
    expect(s.openDirectFlowIds, ['f2']);
    expect(s.openMemberCount, 1);
  });

  test('PLV-02 S2 房贷应付移入规划：流出口径按整笔，统计口径只按利息计支出', () {
    final ops = <Op>[
      AccountClaimed(
        id: 'claim',
        deviceId: 'dev',
        recordedAt: now,
        accountId: 'acct:招行',
        name: '招行',
        type: AccountType.bankCard,
        openingBalanceCents: 0,
      ),
      Borrowed(
        id: 'loan',
        deviceId: 'dev',
        recordedAt: now,
        // 借入：来源是对外的银行，没有账户；到账在我的招行卡。
        fromAccountId: null,
        toAccountId: 'acct:招行',
        amountCents: 62000000,
        borrowedAt: DateTime(2026, 1, 1),
        reason: '房贷',
        advanceKind: AdvanceKind.debt,
      ),
      PlanCreated(
        id: 'p-loan',
        deviceId: 'dev',
        recordedAt: now,
        planId: 'p-loan',
        spec: PlanSpec(title: '房贷'),
      ),
      RecurringRuleCreated(
        id: 'r-loan',
        deviceId: 'dev',
        recordedAt: now,
        ruleId: 'r-loan',
        planId: 'p-loan',
        version: RecurringRuleVersion(
          effectiveFrom: DateTime(2026, 12, 15),
          kind: PlanKind.payable,
          title: '房贷月供',
          amount: AmountPolicy.fixed(680000),
          recurrence: const RecurrenceSpec(
            interval: 1,
            unit: RecurrenceUnit.month,
          ),
          timingCertainty: TimingCertainty.fixed,
          commitment: CommitmentKind.committed,
          advanceId: 'loan',
          principalCents: 380000,
          endDate: DateTime(2027, 2, 15),
        ),
      ),
    ];
    final evidence = fold(ops);
    final view = derivePlanView(
      ledger: derive(evidence),
      planning: derivePlanning(evidence, now: now),
      now: now,
    );
    final s = view.summaryById('p-loan')!;
    // 12-15、1-15、2-15 共 3 期：每期流出 6800，利息支出 3000，归还本金 3800。
    expect(s.openOutCents, 680000 * 3);
    expect(s.openExpenseCents, 300000 * 3);
    expect(s.openRepaymentCents, 380000 * 3);
    expect(s.openTransferCents, 0);
    expect(s.openIncomeCents, 0);
    expect(s.funding, isNull);
    expect(s.openRuleIds, ['r-loan']);
    expect(s.effectiveStartAt, DateTime(2026, 12, 15));
    // 规划期没填时用成员日期补；未结期数与往来页摘要同源。
    expect(s.effectiveEndAt, DateTime(2027, 2, 15));
  });

  test('PLV-03 S4 换手机规划净额先负后正，最低 -12000 期末 +3000', () {
    final ops = <Op>[
      PlanCreated(
        id: 'phone',
        deviceId: 'dev',
        recordedAt: now,
        planId: 'phone',
        spec: PlanSpec(title: '换手机'),
      ),
      FutureFlowAdded(
        id: 'buy',
        deviceId: 'dev',
        recordedAt: now,
        spec: spec('buy', 1200000, DateTime(2026, 12, 10)),
        planId: 'phone',
      ),
      FutureFlowAdded(
        id: 'salary',
        deviceId: 'dev',
        recordedAt: now,
        spec: spec(
          'salary',
          1500000,
          DateTime(2027, 1, 25),
          kind: PlanKind.income,
        ),
        planId: 'phone',
      ),
    ];
    final evidence = fold(ops);
    final view = derivePlanView(
      ledger: derive(evidence),
      planning: derivePlanning(evidence, now: now),
      now: now,
    );
    final curve = view.summaryById('phone')!.netCurve!;
    expect(curve.minCents, -1200000);
    expect(curve.minAt, DateTime(2026, 12, 10));
    expect(curve.endingCents, 300000);
  });

  test('PLV-04 S10 派生归集含期间未关联支出，已关联机票不重复', () {
    final ops = <Op>[
      PlanCreated(
        id: 'trip',
        deviceId: 'dev',
        recordedAt: now,
        planId: 'trip',
        spec: PlanSpec(
          title: '日本旅行',
          startAt: DateTime(2026, 11, 20),
          endAt: DateTime(2026, 11, 27),
          collect: PlanCollect.window,
        ),
      ),
      FutureFlowAdded(
        id: 'flight',
        deviceId: 'dev',
        recordedAt: now,
        spec: spec('flight', 300000, DateTime(2026, 11, 20)),
        planId: 'trip',
      ),
      ..._expense('tx-flight', 300000, DateTime(2026, 11, 20, 9)),
      ..._expense('tx-taxi', 8000, DateTime(2026, 11, 21, 14)),
      FutureFlowSettlementLinked(
        id: 'link',
        deviceId: 'dev',
        recordedAt: now,
        futureFlowId: 'flight',
        // 派生流水 id = raw id + 行号。
        txnId: 'txn:raw-tx-flight:0',
        amountCents: 300000,
      ),
    ];
    final evidence = fold(ops);
    final view = derivePlanView(
      ledger: derive(evidence),
      planning: derivePlanning(evidence, now: now),
      now: now,
    );
    final s = view.summaryById('trip')!;
    // 打车没预先计划，按规划期归集；机票已经关联到期次，不重复。
    expect(s.collectedExpenseCents, 8000);
    expect(s.actualSpentCents, 308000);
    expect(s.settled.outCents, 300000);
  });

  test('PLV-05 从未引用且无留存的已结束规划隐藏，不进可见列表', () {
    final ops = <Op>[
      PlanCreated(
        id: 'empty',
        deviceId: 'dev',
        recordedAt: now,
        planId: 'empty',
        spec: PlanSpec(title: '草稿'),
      ),
      PlanClosed(
        id: 'close',
        deviceId: 'dev',
        recordedAt: now,
        planId: 'empty',
      ),
    ];
    final evidence = fold(ops);
    final view = derivePlanView(
      ledger: derive(evidence),
      planning: derivePlanning(evidence, now: now),
      now: now,
    );
    expect(view.summaries, isEmpty);
    expect(view.summaryById('empty')!.hidden, isTrue);
  });
}
