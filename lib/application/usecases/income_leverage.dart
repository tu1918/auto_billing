import '../../domain/model/income_leverage.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/model/spending_plan_view.dart';
import '../session/ledger_session.dart';

/// 设置支出预算的收入负债比上限（百分比，0–100）。
final class SetIncomeLeverageLimitUseCase {
  const SetIncomeLeverageLimitUseCase({required this.session});

  final LedgerSession session;

  Future<String> call({required int percent}) async {
    if (percent < 0 || percent > 100) {
      throw ArgumentError.value(percent, 'percent', '收入负债比上限需在 0–100 之间');
    }
    String? createdId;
    await session.run((tx) async {
      tx.append((id, now) {
        createdId = id;
        return IncomeLeverageLimitSet(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          percent: percent,
        );
      });
    });
    return createdId!;
  }
}

/// 把 [addedFloorCents] 的支出下限放进可支配曲线后，检查收入负债比。
///
/// 超前金额取曲线窗口最低点跌破 0 的部分（`shortfallCents`），预期收入取
/// 窗口内确定性收入合计；没有收入计划时回退为最近 12 个月实际收入合计。
IncomeLeverageCheck checkBudgetIncomeLeverage({
  required LedgerSession session,
  required int addedFloorCents,
}) {
  final now = session.now;
  final today = DateTime(now.year, now.month, now.day);
  final added = addedFloorCents > 0 ? addedFloorCents : 0;
  final view = session.spendingPlan(
    rangeStart: today,
    rangeEnd: DateTime(today.year, today.month, today.day + 365),
    drafts: [
      if (added > 0)
        SpendingPlanDraft(
          id: 'income-leverage-check',
          title: '待保存支出预算',
          cents: added,
          day: today,
        ),
    ],
  );
  final expectedIncome = view.expectedIncomeCents > 0
      ? view.expectedIncomeCents
      : trailingActualIncomeCents(session, today);
  return IncomeLeverageCheck(
    expectedIncomeCents: expectedIncome,
    gapCents: view.shortfallCents,
    limitPercent: session.view.incomeLeverageLimitPercent,
  );
}

/// 最近 12 个月的实际收入合计（只算计入收支的收入流水）。
int trailingActualIncomeCents(LedgerSession session, DateTime today) {
  final start = DateTime(today.year - 1, today.month, today.day);
  final end = DateTime(today.year, today.month, today.day + 1);
  var total = 0;
  for (final txn in session.view.txnsOf()) {
    if (!txn.isEffective) continue;
    if (txn.flow != FlowKind.income) continue;
    if (txn.occurredAt.isBefore(start)) continue;
    if (!txn.occurredAt.isBefore(end)) continue;
    total += txn.amountCents;
  }
  return total;
}
