import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/derive_window_dues.dart';
import 'package:flowledger/domain/fold.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/model/planning_view.dart';

/// 2026 年 12 月的窗口：左闭右开。
final _december = (
  start: DateTime(2026, 12, 1),
  end: DateTime(2027, 1, 1),
);

final t0 = DateTime(2026, 11, 7, 10, 0);

/// 对外借出（toAccountId 为空）：钱从我的账户出去，是应收。
Borrowed lentOut({
  String id = 'r1',
  int amount = 30000,
  DateTime? due,
}) => Borrowed(
  id: id,
  deviceId: 'dev',
  recordedAt: t0,
  fromAccountId: 'acct:cash',
  toAccountId: null,
  amountCents: amount,
  dueAt: due,
  reason: '借出',
);

/// 对外借入（借入到账）：是应付。
Borrowed debt({
  String id = 'p1',
  int amount = 20000,
  DateTime? due,
}) => Borrowed(
  id: id,
  deviceId: 'dev',
  recordedAt: t0,
  fromAccountId: null,
  toAccountId: 'acct:cash',
  amountCents: amount,
  dueAt: due,
  reason: '借入',
  advanceKind: AdvanceKind.debt,
);

/// 账户间挪用：内部往来，两侧相抵。
Borrowed internal({
  String id = 'i1',
  int amount = 10000,
  DateTime? due,
}) => Borrowed(
  id: id,
  deviceId: 'dev',
  recordedAt: t0,
  fromAccountId: 'acct:a',
  toAccountId: 'acct:b',
  amountCents: amount,
  dueAt: due,
  reason: '挪用',
);

PlannedFlowSpec installmentSpec({
  String id = 'f1',
  required PlanKind kind,
  required String advanceId,
  required int amount,
  required DateTime at,
  String? fromAccountId,
  String? toAccountId,
}) => PlannedFlowSpec(
  id: id,
  kind: kind,
  title: '分期归还',
  amount: AmountPolicy.fixed(amount),
  timingCertainty: TimingCertainty.fixed,
  commitment: CommitmentKind.committed,
  fromAccountId: fromAccountId,
  toAccountId: toAccountId,
  advanceId: advanceId,
  expectedAt: at,
);

FutureFlow flow({
  String id = 'f1',
  PlanKind kind = PlanKind.receivable,
  String? advanceId,
  int amount = 5000,
  DateTime? at,
  FutureFlowState state = FutureFlowState.planned,
  String? from,
  String? to,
}) => FutureFlow(
  spec: installmentSpec(
    id: id,
    kind: kind,
    advanceId: advanceId ?? 'r1',
    amount: amount,
    at: at ?? DateTime(2026, 12, 5),
    fromAccountId: from,
    toAccountId: to,
  ),
  state: state,
);

void main() {
  test('WD-01 对外应收按到期日切窗', () {
    final view = derive(fold([
      lentOut(due: DateTime(2026, 12, 8)),
    ]));
    final dues = deriveWindowDues(
      view: view,
      planning: PlanningView.empty,
      start: _december.start,
      end: _december.end,
    );
    expect(dues.receivableCents, 30000);
    expect(dues.receivableCount, 1);
    expect(dues.payableCents, 0);

    // 窗口外（11 月）不算。
    final november = deriveWindowDues(
      view: view,
      planning: PlanningView.empty,
      start: DateTime(2026, 11, 1),
      end: DateTime(2026, 12, 1),
    );
    expect(november.receivableCents, 0);
    expect(november.receivableCount, 0);
  });

  test('WD-02 借入是应付，内部挪用两边都不进', () {
    final view = derive(fold([
      debt(due: DateTime(2026, 12, 10), amount: 20000),
      internal(due: DateTime(2026, 12, 11), amount: 10000),
    ]));
    final dues = deriveWindowDues(
      view: view,
      planning: PlanningView.empty,
      start: _december.start,
      end: _december.end,
    );
    expect(dues.payableCents, 20000);
    expect(dues.payableCount, 1);
    expect(dues.receivableCents, 0);
    expect(dues.receivableCount, 0);
  });

  test('WD-03 挂分期计划的欠条按窗口内的期次切，不与未结合计相加', () {
    final borrow = lentOut(id: 'r2', amount: 100000, due: DateTime(2026, 12, 8));
    final view = derive(fold([borrow]));
    final planning = PlanningView(
      rules: const [],
      flows: [
        flow(
          id: 'd1',
          advanceId: 'r2',
          amount: 5000,
          at: DateTime(2026, 12, 5),
        ),
        flow(
          id: 'd2',
          advanceId: 'r2',
          amount: 5000,
          at: DateTime(2027, 1, 5),
        ),
      ],
    );
    final dues = deriveWindowDues(
      view: view,
      planning: planning,
      start: _december.start,
      end: _december.end,
    );
    // 只算 12 月那期，不是欠条未结 100000 + 期次 5000。
    expect(dues.receivableCents, 5000);
    expect(dues.receivableCount, 1);
  });

  test('WD-04 已跳过的期次不算，待确认（逾期）的期次照算', () {
    final view = derive(fold([lentOut(id: 'r3', amount: 10000)]));
    final planning = PlanningView(
      rules: const [],
      flows: [
        flow(
          id: 's1',
          advanceId: 'r3',
          amount: 5000,
          at: DateTime(2026, 12, 5),
          state: FutureFlowState.skipped,
        ),
        flow(
          id: 'o1',
          advanceId: 'r3',
          amount: 5000,
          at: DateTime(2026, 12, 6),
          state: FutureFlowState.overdue,
        ),
      ],
    );
    final dues = deriveWindowDues(
      view: view,
      planning: planning,
      start: _december.start,
      end: _december.end,
    );
    expect(dues.receivableCents, 5000);
    expect(dues.receivableCount, 1);
  });

  test('WD-05 已结清的欠条不进窗口', () {
    final view = derive(fold([
      lentOut(due: DateTime(2026, 12, 8)),
      BorrowRepaid(
        id: 'rep1',
        deviceId: 'dev',
        recordedAt: t0.add(const Duration(days: 1)),
        borrowId: 'r1',
        amountCents: 30000,
      ),
    ]));
    final dues = deriveWindowDues(
      view: view,
      planning: PlanningView.empty,
      start: _december.start,
      end: _december.end,
    );
    expect(dues.receivableCents, 0);
    expect(dues.receivableCount, 0);
  });

  test('WD-06 预计转移单列，不混进待收待还', () {
    final view = derive(fold([lentOut(due: DateTime(2026, 12, 8))]));
    final planning = PlanningView(
      rules: const [],
      flows: [
        flow(
          id: 't1',
          kind: PlanKind.transfer,
          advanceId: null,
          amount: 200000,
          at: DateTime(2026, 12, 15),
          from: 'acct:a',
          to: 'acct:b',
        ),
        flow(
          id: 't2',
          kind: PlanKind.transfer,
          advanceId: null,
          amount: 100000,
          at: DateTime(2027, 1, 15),
          from: 'acct:a',
          to: 'acct:b',
        ),
      ],
    );
    final dues = deriveWindowDues(
      view: view,
      planning: planning,
      start: _december.start,
      end: _december.end,
    );
    expect(dues.plannedTransferCents, 200000);
    expect(dues.plannedTransferCount, 1);
    // 转移不影响待收待还口径。
    expect(dues.receivableCents, 30000);
    expect(dues.payableCents, 0);
  });
}
