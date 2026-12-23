import '../../domain/derive_pool_deficit.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/pool_deficit.dart';
import '../session/ledger_session.dart';
import 'plan_budget.dart';
import 'plan_semantics.dart';

/// 资金池结账后的补回安排：上一次结账周期流入盖不住流出时，提示用户补回。
///
/// 补回本身就是一个目标账户：`usage = goal`，目标金额是 δ，分期时写每月留存。
/// 它和普通攒钱计划同一套模型，只是创建入口来自结账差额。
final class PoolRecoveryUseCase {
  const PoolRecoveryUseCase({required this.session});

  final LedgerSession session;

  /// 上一个结账周期还需要处理的资金池亏空；没有或已处理过返回空。
  PoolDeficitAssessment? pending() => assessPoolDeficit(
    ledger: session.view,
    evidence: session.evidence,
    now: session.now,
  );

  /// 按用户的选择安排补回；`dismissed` 只记录不补回，返回空。
  Future<String?> arrange({
    required PoolDeficitAssessment assessment,
    required PoolDeficitMode mode,
    int installments = 3,
  }) async {
    if (assessment.deficitCents <= 0) return null;
    if (mode == PoolDeficitMode.dismissed) {
      await _record(assessment, mode: PoolDeficitMode.dismissed);
      return null;
    }
    final count = mode == PoolDeficitMode.installment
        ? (installments < 1 ? 1 : installments)
        : 1;
    final now = session.now;
    final today = DateTime(now.year, now.month, now.day);
    final ref = await PlanBudgetUseCase(session: session).create(
      CreatePlanBudget(
        title: '补回资金池 · ${assessment.periodKey}',
        direction: PlanBudgetDirection.inflow,
        amountCents: assessment.deficitCents,
        period: PlanBudgetPeriod(start: today, end: _addMonths(today, count)),
        projection: const PlanBudgetStraightLineProjection(),
      ),
    );
    await PlanSemanticsUseCase(session: session).configure(
      ConfigurePlanSemantics(
        nodeId: ref.id,
        commitment: CommitmentKind.discretionary,
        usage: PlanUsage.goal,
        goalTargetCents: assessment.deficitCents,
        periodicSaveCents: mode == PoolDeficitMode.installment
            ? _ceilDiv(assessment.deficitCents, count)
            : null,
      ),
    );
    await _record(
      assessment,
      mode: mode,
      goalId: ref.id,
      installments: count,
    );
    return ref.id;
  }

  Future<void> _record(
    PoolDeficitAssessment assessment, {
    required PoolDeficitMode mode,
    String? goalId,
    int? installments,
  }) async {
    await session.run((tx) async {
      tx.append(
        (id, now) => PoolDeficitHandled(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          periodMonth: assessment.periodKey,
          deficitCents: assessment.deficitCents,
          mode: mode,
          goalId: goalId,
          installments: installments,
        ),
      );
    });
  }

  int _ceilDiv(int value, int divisor) =>
      divisor == 0 ? 0 : (value + divisor - 1) ~/ divisor;

  DateTime _addMonths(DateTime value, int months) {
    final total = value.month - 1 + months;
    final year = value.year + total ~/ 12;
    final month = total % 12 + 1;
    final last = DateTime(year, month + 1, 0).day;
    return DateTime(year, month, value.day > last ? last : value.day);
  }
}
