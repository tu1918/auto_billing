import 'model/ledger_view.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';

/// 首页提示条按时间窗切的数字。
///
/// 两套口径，永不合计：
/// - 待收 / 待还：实际债务（欠条）的到期切片。挂了分期计划的欠条按
///   窗口内的归还期次切，期次和欠条未结不相加；没挂计划的按到期日切。
/// - 预计转移：计划层转移期次的窗口合计，只是「预计」，不是债。
final class WindowDues {
  const WindowDues({
    this.receivableCents = 0,
    this.receivableCount = 0,
    this.payableCents = 0,
    this.payableCount = 0,
    this.plannedTransferCents = 0,
    this.plannedTransferCount = 0,
  });

  /// 窗口内到期的对外应收，含分期期次；条目数是欠条或期次的条数。
  final int receivableCents;
  final int receivableCount;

  /// 窗口内到期的对外应付。信贷账户欠款没有到期日，不在这里。
  final int payableCents;
  final int payableCount;

  /// 窗口内的计划转移期次（含挂内部欠条的逐期补回）。
  final int plannedTransferCents;
  final int plannedTransferCount;
}

/// 与 [PlanningView.borrowPlanSummary] 一致的未结期次状态集合：
/// 逾期的期次在结清、跳过、取消之前仍算「要动的钱」。
const _openPlanStates = {
  FutureFlowState.planned,
  FutureFlowState.due,
  FutureFlowState.overdue,
  FutureFlowState.partiallySettled,
};

DateTime? _scheduledAt(PlannedFlowSpec spec) =>
    spec.expectedAt ?? spec.expectedWindow?.from;

bool _inWindow(DateTime? at, DateTime start, DateTime end) =>
    at != null && !at.isBefore(start) && at.isBefore(end);

/// 汇总窗口内的到期往来与计划转移。
///
/// - 窗口左闭右开：`[start, end)`。
/// - 内部往来（账户间欠条）两侧相抵，不进待收待还，与资产卡口径一致。
/// - 挂了分期计划的欠条只按窗口内的期次合计；不满足窗口的期次不算。
/// - 没挂计划、没填到期日的欠条没有时间信息，不进任何窗口。
WindowDues deriveWindowDues({
  required LedgerView view,
  required PlanningView planning,
  required DateTime start,
  required DateTime end,
}) {
  var receivableCents = 0;
  var receivableCount = 0;
  var payableCents = 0;
  var payableCount = 0;

  for (final borrow in view.borrows) {
    if (borrow.cancelled || borrow.isSettled) continue;
    // 内部欠条与账户欠款（信用卡等）不在对外往来口径里。
    final receivable = borrow.isExternalReceivable;
    final payable = borrow.isPayable;
    if (!receivable && !payable) continue;

    // 挂了分期计划的欠条：按窗口内的归还期次切。
    final installments = planning.flows
        .where(
          (flow) =>
              flow.spec.advanceId == borrow.id &&
              flow.spec.kind == (receivable ? PlanKind.receivable : PlanKind.payable) &&
              _openPlanStates.contains(flow.state) &&
              _inWindow(_scheduledAt(flow.spec), start, end),
        )
        .toList();
    if (installments.isNotEmpty) {
      for (final flow in installments) {
        if (receivable) {
          receivableCents += flow.remainingCents;
          receivableCount++;
        } else {
          payableCents += flow.remainingCents;
          payableCount++;
        }
      }
      continue;
    }

    // 没挂计划的欠条：整笔未结金额按到期日切。
    if (_inWindow(borrow.dueAt, start, end)) {
      if (receivable) {
        receivableCents += borrow.outstandingCents;
        receivableCount++;
      } else {
        payableCents += borrow.outstandingCents;
        payableCount++;
      }
    }
  }

  var plannedTransferCents = 0;
  var plannedTransferCount = 0;
  for (final flow in planning.flows) {
    if (flow.spec.kind != PlanKind.transfer) continue;
    if (!_openPlanStates.contains(flow.state)) continue;
    if (!_inWindow(_scheduledAt(flow.spec), start, end)) continue;
    plannedTransferCents += flow.remainingCents;
    plannedTransferCount++;
  }

  return WindowDues(
    receivableCents: receivableCents,
    receivableCount: receivableCount,
    payableCents: payableCents,
    payableCount: payableCount,
    plannedTransferCents: plannedTransferCents,
    plannedTransferCount: plannedTransferCount,
  );
}
