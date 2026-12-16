import '../../domain/derive_plan_budget.dart';
import '../../domain/model/category.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../session/ledger_session.dart';

/// 所有计划入口共用的附加语义写入口。
final class PlanSemanticsUseCase {
  const PlanSemanticsUseCase({required this.session});

  final LedgerSession session;

  Future<void> configure(ConfigurePlanSemantics command) async {
    final categoryId = _nonEmpty(command.categoryId);
    final counterpartyId = _nonEmpty(command.counterpartyId);
    final preferredAccountId = _nonEmpty(command.preferredAccountId);
    if (command.dailyPaceCents != null && command.dailyPaceCents! <= 0) {
      throw ArgumentError('目标日均节奏必须大于 0');
    }

    await session.run((tx) async {
      final tree = derivePlanBudgetView(tx.evidence);
      final node = tree.byId(command.nodeId);
      if (node == null) throw ArgumentError('计划预算不存在');
      if (preferredAccountId != null && tree.childrenOf(node.id).isNotEmpty) {
        throw ArgumentError('只有叶子计划可以关联预计落点账户');
      }

      final category = categoryId == null
          ? null
          : session.view.categories.byId(categoryId);
      if (categoryId != null && category == null) {
        throw ArgumentError('分类不存在');
      }
      final expectedKind = node.direction == PlanBudgetDirection.inflow
          ? CategoryKind.income
          : CategoryKind.expense;
      if (category != null && category.kind != expectedKind) {
        throw ArgumentError('分类方向与计划方向不一致');
      }
      if (counterpartyId != null &&
          session.view.parties.byId(counterpartyId) == null) {
        throw ArgumentError('往来对象不存在');
      }
      if (preferredAccountId != null &&
          !session.view.accounts.any(
            (account) => account.id == preferredAccountId,
          )) {
        throw ArgumentError('首选账户不存在');
      }

      final servesBudgetId = _nonEmpty(command.servesBudgetId);
      if (servesBudgetId != null) {
        final target = session.planBudgetView.byId(servesBudgetId);
        if (target == null) throw ArgumentError('伴生支出预算不存在');
        if (target.direction != PlanBudgetDirection.outflow) {
          throw ArgumentError('攒钱计划只能服务于支出预算');
        }
      }

      final semantics = PlanSemantics(
        nodeId: node.id,
        categoryId: categoryId,
        counterpartyId: counterpartyId,
        preferredAccountId: preferredAccountId,
        commitment: command.commitment,
        rolloverPolicy: command.rolloverPolicy,
        dailyPacingEnabled: command.dailyPacingEnabled,
        dailyPaceCents: command.dailyPaceCents,
        usage: command.usage,
        timingCertainty: command.timingCertainty,
        windowDays: command.windowDays,
        sinkingMode: command.sinkingMode,
        periodicSaveCents: command.periodicSaveCents,
        fundedByBudgetId: command.fundedByBudgetId,
        priority: command.priority,
        collect: command.collect,
        collectCategoryId: command.collectCategoryId,
        initialSavedCents: command.initialSavedCents,
        goalTargetCents: command.goalTargetCents,
        sourceTxnId: command.sourceTxnId,
        servesBudgetId: servesBudgetId,
        savingPlan: command.savingPlan,
      );
      tx.append(
        (id, now) => PlanSemanticsChanged(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          semantics: semantics,
        ),
      );
    });
  }

  /// 调整专项目标的逻辑留存，不移动账户余额，与旧「记留存」保持同一含义。
  Future<void> adjustGoalSaved({
    required String nodeId,
    required int deltaCents,
  }) async {
    await session.run((tx) async {
      final budget = derivePlanBudgetView(tx.evidence);
      final node = budget.byId(nodeId);
      if (node == null) throw ArgumentError('计划预算不存在');
      final semantics = session.planSemantics.of(nodeId);
      if (semantics == null || semantics.usage != PlanUsage.goal) {
        throw ArgumentError('只有专项目标可以记录逻辑留存');
      }
      final nextSaved = semantics.initialSavedCents + deltaCents;
      if (nextSaved < 0) throw ArgumentError('留存不能小于 0');
      final changed = PlanSemantics(
        nodeId: semantics.nodeId,
        categoryId: semantics.categoryId,
        counterpartyId: semantics.counterpartyId,
        preferredAccountId: semantics.preferredAccountId,
        commitment: semantics.commitment,
        rolloverPolicy: semantics.rolloverPolicy,
        dailyPacingEnabled: semantics.dailyPacingEnabled,
        dailyPaceCents: semantics.dailyPaceCents,
        usage: semantics.usage,
        timingCertainty: semantics.timingCertainty,
        windowDays: semantics.windowDays,
        sinkingMode: semantics.sinkingMode,
        periodicSaveCents: semantics.periodicSaveCents,
        fundedByBudgetId: semantics.fundedByBudgetId,
        priority: semantics.priority,
        collect: semantics.collect,
        collectCategoryId: semantics.collectCategoryId,
        initialSavedCents: nextSaved,
        goalTargetCents: semantics.goalTargetCents,
        sourceTxnId: semantics.sourceTxnId,
        servesBudgetId: semantics.servesBudgetId,
        savingPlan: semantics.savingPlan,
      );
      tx.append(
        (id, now) => PlanSemanticsChanged(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          semantics: changed,
        ),
      );
    });
  }

  String? _nonEmpty(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}
