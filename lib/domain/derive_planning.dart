import 'model/evidence.dart';
import 'model/op.dart';
import 'model/planning.dart';
import 'model/planning_view.dart';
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
  final settlementAmounts = <String, Map<String, int>>{};

  for (var order = 0; order < evidence.decisions.length; order++) {
    final op = evidence.decisions[order];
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
      case FutureFlowCancelled(:final futureFlowId):
        cancelled.add(futureFlowId);
      case FutureFlowSettlementLinked(
        :final futureFlowId,
        :final txnId,
        :final amountCents,
      ):
        (settlementAmounts[futureFlowId] ??= {})[txnId] = amountCents;
      case FutureFlowSettlementUnlinked(:final futureFlowId, :final txnId):
        settlementAmounts[futureFlowId]?.remove(txnId);
      default:
        break;
    }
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
      final hardEnd = _earliest([segmentEnd, windowEnd, version.endDate, stop]);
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
      final end = _earliest([windowEnd, version.endDate, stop]);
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
      ),
    );
  }
  generated.addAll(directSpecs);

  final flows = [
    for (final spec in generated.values)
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
        ),
        settledCents: _settledOf(spec.id, settlementAmounts),
      ),
  ]..sort(_compareFlows);

  rules.sort((a, b) => a.id.compareTo(b.id));
  return PlanningView(
    rules: List.unmodifiable(rules),
    flows: List.unmodifiable(flows),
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
  sourceRuleId: ruleId,
  occurrenceKey: key,
);

FutureFlowState _stateOf(
  PlannedFlowSpec spec, {
  required DateTime now,
  required bool isSuperseded,
  required bool cancelled,
  required bool skipped,
  required int settledCents,
}) {
  if (cancelled) return FutureFlowState.cancelled;
  if (skipped) return FutureFlowState.skipped;
  if (settledCents >= spec.amount.expectedCents) {
    return FutureFlowState.settled;
  }
  if (settledCents > 0) return FutureFlowState.partiallySettled;
  if (isSuperseded) return FutureFlowState.superseded;
  final at = spec.expectedAt ?? spec.expectedWindow?.from;
  return at != null && !at.isAfter(now)
      ? FutureFlowState.due
      : FutureFlowState.planned;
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
