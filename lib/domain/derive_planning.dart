import 'derive_plan_state.dart';
import 'model/evidence.dart';
import 'model/op.dart';
import 'model/plan.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';
import 'model/time_window.dart';
import 'rules/recurrence.dart';

PlanningView derivePlanning(
  Evidence evidence, {
  required DateTime now,
  int pastMonths = 12,
  int aheadMonths = 24,
}) {
  final windowStart = _shiftMonths(now, -pastMonths);
  final windowEnd = _shiftMonths(now, aheadMonths);
  final versionEntries = <String, List<_VersionEntry>>{};
  final stoppedFrom = <String, DateTime>{};
  final directSpecs = <String, PlannedFlowSpec>{};
  final skipped = <String>{};
  final cancelled = <String>{};
  final deleted = <String>{};
  final settlementAmounts = <String, Map<String, int>>{};

  // 欠条的未结金额，用来折出挂欠条期次的状态：
  // 欠条已结清或已取消时，它下面还没结清的期次派生为 cancelled。
  final borrowedAmounts = <String, int>{};
  final repaidByBorrow = <String, int>{};
  final writtenOffByBorrow = <String, int>{};
  final cancelledBorrows = <String>{};
  final planState = PlanStateFold();

  for (var order = 0; order < evidence.decisions.length; order++) {
    final op = evidence.decisions[order];
    planState.apply(op);
    switch (op) {
      case RecurringRuleCreated(:final ruleId, :final version):
        (versionEntries[ruleId] ??= []).add(
          _VersionEntry(version: version, order: order),
        );
      case RecurringRuleRevised(:final ruleId, :final version):
        (versionEntries[ruleId] ??= []).add(
          _VersionEntry(version: version, order: order),
        );
      case RecurringRuleStopped(:final ruleId, :final effectiveFrom):
        stoppedFrom[ruleId] = effectiveFrom;
      case FutureFlowAdded(:final spec):
        directSpecs[spec.id] = spec;
      case FutureFlowSkipped(:final futureFlowId):
        skipped.add(futureFlowId);
      case FutureFlowSkipUndone(:final futureFlowId):
        skipped.remove(futureFlowId);
      case FutureFlowCancelled(:final futureFlowId):
        cancelled.add(futureFlowId);
      case FutureFlowDeleted(:final futureFlowId):
        deleted.add(futureFlowId);
      case FutureFlowSettlementLinked(
        :final futureFlowId,
        :final txnId,
        :final amountCents,
      ):
        (settlementAmounts[futureFlowId] ??= {})[txnId] = amountCents;
      case FutureFlowSettlementUnlinked(:final futureFlowId, :final txnId):
        settlementAmounts[futureFlowId]?.remove(txnId);
      case Borrowed(:final id, :final amountCents):
        borrowedAmounts[id] = amountCents;
      case BorrowRepaid(:final borrowId, :final amountCents):
        repaidByBorrow[borrowId] =
            (repaidByBorrow[borrowId] ?? 0) + amountCents;
      case BorrowWrittenOff(:final borrowId, :final amountCents):
        writtenOffByBorrow[borrowId] =
            (writtenOffByBorrow[borrowId] ?? 0) + amountCents;
      case BorrowCancelled(:final borrowId):
        cancelledBorrows.add(borrowId);
      default:
        break;
    }
  }

  int? borrowOutstandingOf(String advanceId) {
    final amount = borrowedAmounts[advanceId];
    if (amount == null) return null;
    final repaid = repaidByBorrow[advanceId] ?? 0;
    final writtenOff = writtenOffByBorrow[advanceId] ?? 0;
    if (cancelledBorrows.contains(advanceId) &&
        repaid == 0 &&
        writtenOff == 0) {
      return 0;
    }
    final left = amount - repaid - writtenOff;
    return left < 0 ? 0 : left;
  }

  final generated = <String, PlannedFlowSpec>{};
  final supersededKeys = <String>{};
  final rules = <RecurringRule>[];
  for (final entry in versionEntries.entries) {
    final entries = [...entry.value]
      ..sort((a, b) {
        final byDate = a.version.effectiveFrom.compareTo(
          b.version.effectiveFrom,
        );
        return byDate != 0 ? byDate : a.order.compareTo(b.order);
      });
    if (entries.isEmpty) continue;
    final anchor = entries.first.version.effectiveFrom;
    final stop = stoppedFrom[entry.key];

    for (var index = 0; index < entries.length; index++) {
      final version = entries[index].version;
      final segmentEnd = index + 1 < entries.length
          ? entries[index + 1].version.effectiveFrom
          : windowEnd;
      // endDate 含当天：结束日恰好落在某一期的规则也要生成那一期。
      final hardEnd = _earliest([
        segmentEnd,
        windowEnd,
        _inclusiveEnd(version.endDate),
        stop,
      ]);
      if (hardEnd == null) continue;
      final start = version.effectiveFrom.isAfter(windowStart)
          ? version.effectiveFrom
          : windowStart;
      if (!start.isBefore(hardEnd)) continue;
      final dates = occurrencesBetween(
        anchor: anchor,
        spec: version.recurrence,
        start: start,
        end: hardEnd,
      );
      for (final date in dates) {
        final key = recurringOccurrenceKey(entry.key, date);
        generated[key] = _specOf(entry.key, key, date, version);
      }
    }

    final candidates = <String, PlannedFlowSpec>{};
    for (final candidateEntry in entries) {
      final version = candidateEntry.version;
      final end = _earliest([windowEnd, _inclusiveEnd(version.endDate), stop]);
      if (end == null) continue;
      final start = version.effectiveFrom.isAfter(windowStart)
          ? version.effectiveFrom
          : windowStart;
      if (!start.isBefore(end)) continue;
      final dates = occurrencesBetween(
        anchor: anchor,
        spec: version.recurrence,
        start: start,
        end: end,
      );
      for (final date in dates) {
        final key = recurringOccurrenceKey(entry.key, date);
        candidates.putIfAbsent(
          key,
          () => _specOf(entry.key, key, date, version),
        );
      }
    }
    for (final candidate in candidates.entries) {
      if (generated.containsKey(candidate.key)) continue;
      generated[candidate.key] = candidate.value;
      final settled = _settledOf(candidate.value.id, settlementAmounts);
      if (settled == 0) supersededKeys.add(candidate.key);
    }

    rules.add(
      RecurringRule(
        id: entry.key,
        anchorDate: anchor,
        versions: List.unmodifiable([
          for (final versionEntry in entries) versionEntry.version,
        ]),
        stoppedFrom: stop,
        planId: planState.membership.ofRule(entry.key),
      ),
    );
  }
  generated.addAll(directSpecs);
  final membership = planState.membership;

  final flows = [
    for (final spec in generated.values)
      if (!deleted.contains(spec.id))
        FutureFlow(
          spec: spec,
          state: _stateOf(
            spec,
            now: now,
            isSuperseded:
                spec.occurrenceKey != null &&
                supersededKeys.contains(spec.occurrenceKey),
            cancelled: cancelled.contains(spec.id),
            skipped: skipped.contains(spec.id),
            settledCents: _settledOf(spec.id, settlementAmounts),
            advanceId: spec.advanceId,
            borrowOutstandingOf: borrowOutstandingOf,
          ),
          settledCents: _settledOf(spec.id, settlementAmounts),
          planId: spec.sourceRuleId != null
              ? membership.ofRule(spec.sourceRuleId!)
              : membership.ofDirectFlow(spec.id),
        ),
  ]..sort(_compareFlows);

  rules.sort((a, b) => a.id.compareTo(b.id));
  final settledByPlan = derivePlanSettledTotals(
    membership: membership,
    settlementAmounts: settlementAmounts,
    directSpecs: directSpecs,
    rules: rules,
  );
  final fundings = derivePlanFundings(
    membership: membership,
    flows: flows,
    savedByPlan: planState.savedByPlan,
    settledByPlan: settledByPlan,
    closedPlans: planState.closed,
    pausedPlans: planState.paused,
    now: now,
  );
  final plans = [
    for (final entry in membership.all.entries)
      Plan(
        id: entry.key,
        spec: entry.value,
        closed: planState.closed.contains(entry.key),
        paused: planState.paused.contains(entry.key),
      ),
  ]..sort((a, b) => a.id.compareTo(b.id));

  return PlanningView(
    rules: List.unmodifiable(rules),
    flows: List.unmodifiable(flows),
    plans: List.unmodifiable(plans),
    savedByPlan: Map.unmodifiable(planState.savedByPlan),
    settledByPlan: settledByPlan,
    fundings: fundings,
    settledTxnIds: Set.unmodifiable({
      for (final links in settlementAmounts.values) ...links.keys,
    }),
    referencedPlans: Set.unmodifiable(planState.referenced),
    pausedPlans: Set.unmodifiable(planState.paused),
    deletedPlans: Set.unmodifiable(planState.deleted),
  );
}

PlannedFlowSpec _specOf(
  String ruleId,
  String key,
  DateTime date,
  RecurringRuleVersion version,
) => PlannedFlowSpec(
  id: recurringFlowId(ruleId, date),
  kind: version.kind,
  title: version.title,
  amount: version.amount,
  timingCertainty: version.timingCertainty,
  commitment: version.commitment,
  categoryId: version.categoryId,
  accountId: version.accountId,
  fromAccountId: version.fromAccountId,
  toAccountId: version.toAccountId,
  advanceId: version.advanceId,
  principalCents: version.principalCents,
  counterparty: version.counterparty,
  expectedAt: date,
  // 浮动天数 > 0 时带整段范围：首日 0 点到首日 + N + 1 天 0 点，左闭右开。
  expectedWindow: version.windowDays > 0
      ? TimeWindow(
          DateTime(date.year, date.month, date.day),
          DateTime(date.year, date.month, date.day + version.windowDays + 1),
        )
      : null,
  sourceRuleId: ruleId,
  occurrenceKey: key,
);

/// 某一期的规格：按该期首日取规则版本。期次 id 里有日期，不需要重新排期。
PlannedFlowSpec recurringOccurrenceSpec(RecurringRule rule, DateTime date) =>
    _specOf(
      rule.id,
      recurringOccurrenceKey(rule.id, date),
      date,
      rule.versionAt(date),
    );

FutureFlowState _stateOf(
  PlannedFlowSpec spec, {
  required DateTime now,
  required bool isSuperseded,
  required bool cancelled,
  required bool skipped,
  required int settledCents,
  String? advanceId,
  required int? Function(String advanceId) borrowOutstandingOf,
}) {
  if (cancelled) return FutureFlowState.cancelled;
  if (skipped) return FutureFlowState.skipped;
  if (settledCents >= spec.amount.expectedCents) {
    return FutureFlowState.settled;
  }
  if (settledCents > 0) return FutureFlowState.partiallySettled;
  if (isSuperseded) return FutureFlowState.superseded;
  // 挂欠条的期次：欠条已结清或已取消时，还没结清的期次跟着取消。
  if (advanceId != null) {
    final outstanding = borrowOutstandingOf(advanceId);
    if (outstanding == 0) return FutureFlowState.cancelled;
  }
  // 跳过、取消、结算优先于日期状态；日期按自然日比较。
  final first = spec.expectedAt ?? spec.expectedWindow?.from;
  if (first == null) return FutureFlowState.planned;
  final firstDay = DateTime(first.year, first.month, first.day);
  final last = spec.expectedWindow != null
      // 窗口的 to 是末日后一天 0 点（左闭右开），退一天是末日 0 点。
      ? spec.expectedWindow!.to.subtract(const Duration(days: 1))
      : firstDay;
  final today = DateTime(now.year, now.month, now.day);
  if (today.isBefore(firstDay)) return FutureFlowState.planned;
  if (!today.isAfter(last)) return FutureFlowState.due;
  return FutureFlowState.overdue;
}

int _settledOf(
  String futureFlowId,
  Map<String, Map<String, int>> settlementAmounts,
) =>
    settlementAmounts[futureFlowId]?.values.fold<int>(
      0,
      (sum, amount) => sum + amount,
    ) ??
    0;

DateTime? _earliest(Iterable<DateTime?> values) {
  DateTime? result;
  for (final value in values) {
    if (value == null) continue;
    if (result == null || value.isBefore(result)) result = value;
  }
  return result;
}

/// endDate 含当天：边界挪到次日凌晨，让落在结束日当天的期次也能生成。
DateTime? _inclusiveEnd(DateTime? date) =>
    date == null ? null : DateTime(date.year, date.month, date.day + 1);

int _compareFlows(FutureFlow a, FutureFlow b) {
  final at = a.spec.expectedAt;
  final bt = b.spec.expectedAt;
  if (at == null && bt == null) return a.spec.id.compareTo(b.spec.id);
  if (at == null) return 1;
  if (bt == null) return -1;
  final byDate = at.compareTo(bt);
  return byDate != 0 ? byDate : a.spec.id.compareTo(b.spec.id);
}

DateTime _shiftMonths(DateTime at, int months) => DateTime(
  at.year,
  at.month + months,
  at.day,
  at.hour,
  at.minute,
  at.second,
  at.millisecond,
  at.microsecond,
);

final class _VersionEntry {
  const _VersionEntry({required this.version, required this.order});

  final RecurringRuleVersion version;
  final int order;
}
