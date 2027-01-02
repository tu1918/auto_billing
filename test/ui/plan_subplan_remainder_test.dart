import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/plan_budget_rules.dart';
import 'package:flowledger/ui/adapters/expense_budget_plan_adapter.dart';
import 'package:flowledger/ui/adapters/plan_tree_adapter.dart';

import '../support/planning_test_support.dart';

const _remainderTitle = '剩余额度';

PlanBudgetPeriod _december() =>
    PlanBudgetPeriod(start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 31));

void main() {
  test('新增子计划把父预算剩余金额拆成另一个子计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final rootId = await createExpenseBudgetTree(
      session: session,
      title: '12 月支出预算',
      period: _december(),
      totalCents: 100000,
      ownCents: 100000,
      items: const [],
    );

    await addSubPlan(
      session: session,
      parentId: rootId,
      title: '交通',
      amountCents: 20000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );

    final view = session.planBudgetView;
    final children = view.childrenOf(rootId).toList();
    expect(children, hasLength(2));
    final traffic = children.singleWhere((node) => node.title == '交通');
    final remainder = children.singleWhere(
      (node) => node.title == _remainderTitle,
    );
    expect(traffic.amountCents, 20000);
    expect(remainder.amountCents, 80000);
    expect(session.planSemantics.of(remainder.id)?.usage, PlanUsage.subPlan);
    // 父预算不再留「自己负责」的尾巴，也没有未分配额度；总额保持不变。
    expect(view.ownAmountAt(rootId), 0);
    expect(view.availableAt(rootId), 0);
    expect(view.allocatedByParent(rootId), 100000);
    expect(view.byId(rootId)!.amountCents, 100000);
    expect(diagnosePlanBudget(view), isEmpty);
  });

  test('新增子计划正好用完父预算时不会多出空的剩余子计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final rootId = await createExpenseBudgetTree(
      session: session,
      title: '12 月支出预算',
      period: _december(),
      totalCents: 50000,
      ownCents: 50000,
      items: const [],
    );

    await addSubPlan(
      session: session,
      parentId: rootId,
      title: '全部用完',
      amountCents: 50000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );

    final view = session.planBudgetView;
    expect(view.childrenOf(rootId), hasLength(1));
    expect(view.childrenOf(rootId).single.title, '全部用完');
    expect(view.ownAmountAt(rootId), 0);
    expect(diagnosePlanBudget(view), isEmpty);
  });

  test('再新增子计划时从剩余额度子计划里让出，不扩大父预算', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final rootId = await createExpenseBudgetTree(
      session: session,
      title: '12 月支出预算',
      period: _december(),
      totalCents: 100000,
      ownCents: 100000,
      items: const [],
    );
    await addSubPlan(
      session: session,
      parentId: rootId,
      title: '交通',
      amountCents: 20000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );

    await addSubPlan(
      session: session,
      parentId: rootId,
      title: '餐饮',
      amountCents: 30000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );

    final view = session.planBudgetView;
    final remainder = view
        .childrenOf(rootId)
        .singleWhere((node) => node.title == _remainderTitle);
    expect(view.byId(rootId)!.amountCents, 100000);
    expect(remainder.amountCents, 50000);
    expect(view.allocatedByParent(rootId), 100000);
    expect(view.ownAmountAt(rootId), 0);
    expect(diagnosePlanBudget(view), isEmpty);
  });

  test('新增明细同样从剩余额度子计划让出', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final rootId = await createExpenseBudgetTree(
      session: session,
      title: '12 月支出预算',
      period: _december(),
      totalCents: 100000,
      ownCents: 100000,
      items: const [],
    );
    await addSubPlan(
      session: session,
      parentId: rootId,
      title: '交通',
      amountCents: 20000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );

    await addPlanDetail(
      session: session,
      parentId: rootId,
      title: '打车',
      amountCents: 5000,
      date: DateTime(2026, 12, 10),
    );

    final view = session.planBudgetView;
    final remainder = view
        .childrenOf(rootId)
        .singleWhere((node) => node.title == _remainderTitle);
    expect(remainder.amountCents, 75000);
    expect(view.byId(rootId)!.amountCents, 100000);
    expect(diagnosePlanBudget(view), isEmpty);
  });

  test('子预算超过父预算剩余额度时拒绝，父预算总额不变', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15));
    final rootId = await createExpenseBudgetTree(
      session: session,
      title: '12 月支出预算',
      period: _december(),
      totalCents: 100000,
      ownCents: 100000,
      items: const [],
    );
    await addSubPlan(
      session: session,
      parentId: rootId,
      title: '交通',
      amountCents: 20000,
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );

    await expectLater(
      addSubPlan(
        session: session,
        parentId: rootId,
        title: '餐饮',
        amountCents: 90000,
        start: DateTime(2026, 12, 1),
        end: DateTime(2026, 12, 31),
      ),
      throwsArgumentError,
    );
    final view = session.planBudgetView;
    expect(view.byId(rootId)!.amountCents, 100000);
    expect(view.allocatedByParent(rootId), 100000);
    expect(diagnosePlanBudget(view), isEmpty);
  });
}
