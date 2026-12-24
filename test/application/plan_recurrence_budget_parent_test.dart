import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/application/usecases/plan_recurrence.dart';
import 'package:flowledger/application/usecases/write_off.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_recurrence.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/plan_budget_rules.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/widgets/txn_plan_link.dart';

final _t0 = DateTime(2026, 12, 14, 10, 30);

final class _Clock implements Clock {
  _Clock(this.value);

  DateTime value;

  @override
  DateTime now() => value;
}

final class _IdGen implements IdGen {
  var _next = 0;

  @override
  String newId() => 'bp-${_next++}';
}

Future<LedgerSession> _session() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: _Clock(_t0),
    idGen: _IdGen(),
    deviceId: 'dev',
  );
  await session.load();
  await ClaimAccountUseCase(session: session)(
    accountId: 'acct:零钱',
    name: '零钱',
    type: AccountType.wechatWallet,
    openingBalanceCents: 100000,
  );
  return session;
}

Future<String> _budgetRule(
  LedgerSession session, {
  required String title,
  required int amountCents,
  DateTime? anchor,
}) {
  return PlanRecurrenceUseCase(session: session).create(
    CreatePlanRecurrence(
      title: title,
      direction: PlanBudgetDirection.outflow,
      amountCents: amountCents,
      unit: PlanRecurrenceUnit.month,
      anchorDate: anchor ?? DateTime(2026, 12, 1),
      defaults: const PlanRecurrenceDefaults(),
    ),
  );
}

Future<String> _eventRule(
  LedgerSession session, {
  required String title,
  required int amountCents,
  String? budgetId,
  DateTime? anchor,
}) {
  return PlanRecurrenceUseCase(session: session).create(
    CreatePlanRecurrence(
      title: title,
      direction: PlanBudgetDirection.outflow,
      amountCents: amountCents,
      unit: PlanRecurrenceUnit.month,
      anchorDate: anchor ?? DateTime(2026, 12, 20),
      placement: PlanRecurrencePlacement.onStartDay,
      budgetId: budgetId,
      defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
    ),
  );
}

Future<void> _materializeAll(LedgerSession session, DateTime through) =>
    PlanRecurrenceUseCase(
      session: session,
    ).materializeAllThrough(through);

void main() {
  test('周期期次挂到归属预算的同期节点，额度从预算自己负责里挪出来', () async {
    final session = await _session();
    final budgetId = await _budgetRule(
      session,
      title: '宠物',
      amountCents: 50000,
    );
    final eventId = await _eventRule(
      session,
      title: '宠物医保',
      amountCents: 20000,
      budgetId: budgetId,
    );
    await _materializeAll(session, DateTime(2027, 1, 31));

    final recurrence = session.planRecurrences;
    final budgetNodes = {
      for (final occurrence in recurrence.occurrencesOf(budgetId))
        planBudgetDay(occurrence.period.start): occurrence.nodeId,
    };
    final eventNodes = {
      for (final occurrence in recurrence.occurrencesOf(eventId))
        planBudgetDay(occurrence.period.start): occurrence.nodeId,
    };
    final tree = session.planBudgetView;

    // 12.20 的期次挂在 12 月宠物预算下面，1.20 的挂在 1 月那期下面。
    final december = tree.byId(eventNodes[DateTime(2026, 12, 20)]!)!;
    final january = tree.byId(eventNodes[DateTime(2027, 1, 20)]!)!;
    expect(december.parentId, budgetNodes[DateTime(2026, 12, 1)]);
    expect(january.parentId, budgetNodes[DateTime(2027, 1, 1)]);
    expect(diagnosePlanBudget(tree), isEmpty);

    // 预算总额不变：自己负责 500 - 200，已分配子项 200。
    final decemberBudget = tree.byId(december.parentId!)!;
    expect(decemberBudget.amountCents, 50000);
    expect(tree.ownAmountAt(decemberBudget.id), 30000);
    expect(tree.allocatedByParent(decemberBudget.id), 20000);
  });

  test('核销到周期期次后，核销金额算进上级预算，详情显示上级计划与核销标记', () async {
    final session = await _session();
    final budgetId = await _budgetRule(
      session,
      title: '宠物',
      amountCents: 50000,
    );
    final eventId = await _eventRule(
      session,
      title: '宠物医保',
      amountCents: 20000,
      budgetId: budgetId,
    );
    await _materializeAll(session, DateTime(2027, 1, 31));

    final occurrence = session.planRecurrences
        .occurrencesOf(eventId)
        .firstWhere((item) => item.period.start == DateTime(2026, 12, 20));
    final node = session.planBudgetView.byId(occurrence.nodeId)!;
    final budgetNode = session.planBudgetView.byId(node.parentId!)!;

    final txnId =
        'manual:${await AddTxnUseCase(session: session)(
          accountHint: '零钱',
          amountCents: 20000,
          flow: FlowKind.expense,
          direction: Direction.outflow,
          occurredAt: DateTime(2026, 12, 20),
          counterparty: '宠物医院',
          description: '宠物医保',
        )}';
    await applyTxnWriteOff(
      session: session,
      txnId: txnId,
      target: WriteOffPlanTarget(
        node: node,
        outstandingCents: 20000,
        isRecurring: true,
      ),
      amountCents: 20000,
    );

    final txn = session.view.txnsOf().where((item) => item.id == txnId).single;
    // 核销金额沿路径汇总到上级预算。
    expect(session.projectionQueries.effectivePaidCentsOf(budgetNode.id), 20000);
    // 关联的计划只显示上级预算，期次本身不进「关联的计划」。
    final links = txnPlanLinks(session, txn);
    expect(links.single.nodeId, budgetNode.id);
    expect(links.single.title, '宠物');
    // 期次作为核销标记留在流水上。
    final marks = txnWriteOffMarks(session, txn);
    expect(marks.single.title, '宠物医保');
    expect(marks.single.label, '宠物医保 · 12.20');
  });

  test('预算额度装不下时，期次留在顶层不影响物化', () async {
    final session = await _session();
    final budgetId = await _budgetRule(
      session,
      title: '零花',
      amountCents: 10000,
    );
    final eventId = await _eventRule(
      session,
      title: '宠物医保',
      amountCents: 20000,
      budgetId: budgetId,
    );
    await _materializeAll(session, DateTime(2027, 1, 31));

    final occurrences = session.planRecurrences.occurrencesOf(eventId);
    expect(occurrences, isNotEmpty);
    for (final occurrence in occurrences) {
      expect(session.planBudgetView.byId(occurrence.nodeId)!.parentId, isNull);
    }
    expect(diagnosePlanBudget(session.planBudgetView), isEmpty);
  });

  test('归属预算必须是同方向的预算计划', () async {
    final session = await _session();
    final budgetId = await _budgetRule(
      session,
      title: '宠物',
      amountCents: 50000,
    );
    await expectLater(
      _eventRule(
        session,
        title: '宠物医保',
        amountCents: 20000,
        budgetId: 'missing-rule',
      ),
      throwsArgumentError,
    );
    final eventId = await _eventRule(session, title: '宠物医保', amountCents: 20000);
    await expectLater(
      _eventRule(
        session,
        title: '另一个支出',
        amountCents: 1000,
        budgetId: eventId,
      ),
      throwsArgumentError,
    );
    // 收入方向的周期事件不能归属到支出预算。
    await expectLater(
      PlanRecurrenceUseCase(session: session).create(
        CreatePlanRecurrence(
          title: '工资',
          direction: PlanBudgetDirection.inflow,
          amountCents: 200000,
          unit: PlanRecurrenceUnit.month,
          anchorDate: DateTime(2026, 12, 15),
          budgetId: budgetId,
          defaults: const PlanRecurrenceDefaults(usage: PlanUsage.detail),
        ),
      ),
      throwsArgumentError,
    );
  });

  test('单期预算节点也能作为归属预算：只挂期间覆盖的那些期次', () async {
    final session = await _session();
    final budget = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '十二月宠物预算',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(nodeId: budget.id, usage: PlanUsage.budget),
    );
    final eventId = await _eventRule(
      session,
      title: '宠物医保',
      amountCents: 20000,
      budgetId: budget.id,
    );
    await _materializeAll(session, DateTime(2027, 1, 31));

    final tree = session.planBudgetView;
    final december = session.planRecurrences
        .occurrencesOf(eventId)
        .firstWhere((item) => item.period.start == DateTime(2026, 12, 20));
    expect(tree.byId(december.nodeId)!.parentId, budget.id);
    expect(tree.ownAmountAt(budget.id), 30000);
    // 1.20 的期次不在这笔单期预算的期间里，留在顶层。
    final january = session.planRecurrences
        .occurrencesOf(eventId)
        .firstWhere((item) => item.period.start == DateTime(2027, 1, 20));
    expect(tree.byId(january.nodeId)!.parentId, isNull);
    expect(diagnosePlanBudget(tree), isEmpty);
  });
}
