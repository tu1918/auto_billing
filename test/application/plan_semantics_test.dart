import 'package:flowledger/application/usecases/categories.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/parties.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

void main() {
  test('预计落点账户只允许挂在叶子上，且始终可选', () async {
    final (session, _) = await planningSession();
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    final budget = PlanBudgetUseCase(session: session);
    final parent = await budget.create(
      CreatePlanBudget(
        title: '本月餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        ownAmountCents: 0,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final child = await budget.create(
      CreatePlanBudget(
        parentId: parent.id,
        title: '工作餐',
        direction: PlanBudgetDirection.outflow,
        amountCents: 20000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
      ),
    );
    final usecase = PlanSemanticsUseCase(session: session);

    await expectLater(
      usecase.configure(
        ConfigurePlanSemantics(
          nodeId: parent.id,
          preferredAccountId: accountId,
          commitment: CommitmentKind.committed,
        ),
      ),
      throwsArgumentError,
    );
    // 叶子可以关联，也可以不关联。
    await usecase.configure(
      ConfigurePlanSemantics(
        nodeId: child.id,
        preferredAccountId: accountId,
        commitment: CommitmentKind.committed,
      ),
    );
    await usecase.configure(
      ConfigurePlanSemantics(
        nodeId: parent.id,
        commitment: CommitmentKind.committed,
      ),
    );
    expect(session.planSemantics.of(parent.id)!.preferredAccountId, isNull);
    expect(session.planSemantics.of(child.id)!.preferredAccountId, accountId);
  });

  test('分类、往来对象、首选账户和承诺程度只作为节点的附加语义', () async {
    final (session, _) = await planningSession();
    final categoryId = await CategoryUseCase(session: session)
        .addRoot(kind: CategoryKind.expense, name: '测试餐饮类别');
    final partyId = await PartyUseCase(session: session).add('餐厅');
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 100000,
    );
    final accountId = session.view.accounts.single.id;
    final budget = PlanBudgetUseCase(session: session);
    final ref = await budget.create(
      CreatePlanBudget(
        title: '本月餐饮',
        direction: PlanBudgetDirection.outflow,
        amountCents: 50000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final balanceBefore = Map.of(session.view.balancesCents);

    final usecase = PlanSemanticsUseCase(session: session);
    await usecase.configure(
      ConfigurePlanSemantics(
        nodeId: ref.id,
        categoryId: categoryId,
        counterpartyId: partyId,
        preferredAccountId: accountId,
        commitment: CommitmentKind.committed,
      ),
    );

    final semantics = session.planSemantics.of(ref.id)!;
    expect(semantics.categoryId, categoryId);
    expect(semantics.counterpartyId, partyId);
    expect(semantics.preferredAccountId, accountId);
    expect(semantics.commitment, CommitmentKind.committed);
    expect(session.view.balancesCents, balanceBefore);
    expect(session.fundingAllocations, isEmpty);
    expect(session.planSemantics.all.map((value) => value.nodeId), [ref.id]);

    await budget.revise(
      RevisePlanBudget(
        nodeId: ref.id,
        title: '改名后的餐饮',
        amountCents: 60000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 31),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    expect(session.planSemantics.of(ref.id)?.categoryId, categoryId);
    expect(session.planBudgetView.byId(ref.id)?.amountCents, 60000);
  });

  test('伴生攒钱计划只能指向存在的支出预算', () async {
    final (session, _) = await planningSession();
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '攒钱',
        direction: PlanBudgetDirection.inflow,
        amountCents: 1000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 1),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await expectLater(
      PlanSemanticsUseCase(session: session).configure(
        ConfigurePlanSemantics(
          nodeId: ref.id,
          commitment: CommitmentKind.discretionary,
          usage: PlanUsage.goal,
          servesBudgetId: 'missing',
        ),
      ),
      throwsArgumentError,
    );
  });

  test('方向不一致和悬空引用不会留下语义事件', () async {
    final (session, _) = await planningSession();
    final incomeCategory = await CategoryUseCase(session: session)
        .addRoot(kind: CategoryKind.income, name: '测试收入类别');
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '支出',
        direction: PlanBudgetDirection.outflow,
        amountCents: 1000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 1),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    final usecase = PlanSemanticsUseCase(session: session);

    for (final command in [
      ConfigurePlanSemantics(
        nodeId: ref.id,
        categoryId: incomeCategory,
        commitment: CommitmentKind.discretionary,
      ),
      ConfigurePlanSemantics(
        nodeId: ref.id,
        counterpartyId: 'missing',
        commitment: CommitmentKind.discretionary,
      ),
      ConfigurePlanSemantics(
        nodeId: ref.id,
        preferredAccountId: 'missing',
        commitment: CommitmentKind.discretionary,
      ),
    ]) {
      await expectLater(usecase.configure(command), throwsArgumentError);
    }
    expect(session.planSemantics.of(ref.id), isNull);
    expect(
      session.evidence.decisions.whereType<PlanSemanticsChanged>(),
      isEmpty,
    );
  });

  test('计划语义事件可以保存后原样读取', () async {
    final (session, _) = await planningSession();
    final node = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '支出',
        direction: PlanBudgetDirection.outflow,
        amountCents: 1000,
        period: PlanBudgetPeriod(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 1),
        ),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: node.id,
        commitment: CommitmentKind.committed,
        savingPlan: true,
      ),
    );
    final event = session.evidence.decisions
        .whereType<PlanSemanticsChanged>()
        .single;
    expect(event.semantics.savingPlan, isTrue);
    expect(Op.fromJson(event.toJson()).toJson(), event.toJson());
  });
}
