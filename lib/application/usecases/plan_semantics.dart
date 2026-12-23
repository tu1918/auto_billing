import '../../domain/derive_plan_budget.dart';
import '../../domain/model/category.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../session/ledger_session.dart';
import 'plan_saving.dart';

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

      final savingSourceBudgets = _savingSources(
        tree,
        node.id,
        command.savingSourceBudgets,
      );

      final baselineCents = command.baselineCents;
      if (baselineCents != null) {
        if (baselineCents <= 0) throw ArgumentError('基准金额必须大于 0');
        if (node.direction != PlanBudgetDirection.inflow) {
          throw ArgumentError('只有收入计划可以设置基准金额');
        }
        if (command.usage != PlanUsage.detail &&
            command.usage != PlanUsage.subPlan) {
          throw ArgumentError('只有收入计划的明细可以设置基准金额');
        }
        if (baselineCents > node.amountCents) {
          throw ArgumentError('基准金额不能高于计划金额');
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
        savingAuto: command.savingAuto,
        savingSourceBudgets: savingSourceBudgets,
        baselineCents: baselineCents,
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

  /// 记录专项目标的一笔存入 / 调出明细，不移动账户余额。
  ///
  /// 已攒金额是明细的合计，不再写回 `initialSavedCents`。
  Future<void> adjustGoalSaved({
    required String nodeId,
    required int deltaCents,
  }) async {
    await PlanSavingUseCase(session: session).record(
      goalId: nodeId,
      deltaCents: deltaCents,
      occurredOn: session.now,
    );
  }

  /// 攒钱金额来源：每个来源都必须是已存在的支出计划节点，金额为正。
  Map<String, int> _savingSources(
    PlanBudgetView tree,
    String nodeId,
    Map<String, int> raw,
  ) {
    if (raw.isEmpty) return const {};
    final result = <String, int>{};
    for (final entry in raw.entries) {
      if (entry.value <= 0) throw ArgumentError('来源占用金额必须大于 0');
      final source = tree.byId(entry.key);
      if (source == null) throw ArgumentError('来源计划不存在');
      if (source.id == nodeId) throw ArgumentError('攒钱计划不能从自己占用预算');
      if (source.direction != PlanBudgetDirection.outflow) {
        throw ArgumentError('攒钱金额只能来源于支出计划的预算');
      }
      result[entry.key] = entry.value;
    }
    return result;
  }

  String? _nonEmpty(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}
