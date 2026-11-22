import 'time_window.dart';

enum PlanDirection { inflow, outflow }

enum TimingCertainty { fixed, likely, unknown }

enum AmountCertainty { fixed, range, unknown }

enum CommitmentKind { committed, discretionary }

enum RecurrenceUnit { week, month, year }

enum FutureFlowState {
  planned,
  due,
  partiallySettled,
  settled,
  skipped,
  cancelled,
  superseded,
}

final class RecurrenceSpec {
  const RecurrenceSpec({required this.interval, required this.unit});

  final int interval;
  final RecurrenceUnit unit;

  Map<String, Object?> toJson() => {'interval': interval, 'unit': unit.name};

  factory RecurrenceSpec.fromJson(Map<String, Object?> json) => RecurrenceSpec(
    interval: json['interval']! as int,
    unit: RecurrenceUnit.values.byName(json['unit']! as String),
  );
}

final class AmountPolicy {
  const AmountPolicy._({
    required this.expectedCents,
    required this.minCents,
    required this.maxCents,
    required this.certainty,
  });

  factory AmountPolicy.fixed(int cents) {
    _validateRange(expectedCents: cents, minCents: cents, maxCents: cents);
    return AmountPolicy._(
      expectedCents: cents,
      minCents: cents,
      maxCents: cents,
      certainty: AmountCertainty.fixed,
    );
  }

  factory AmountPolicy.range({
    required int expectedCents,
    required int minCents,
    required int maxCents,
  }) {
    _validateRange(
      expectedCents: expectedCents,
      minCents: minCents,
      maxCents: maxCents,
    );
    return AmountPolicy._(
      expectedCents: expectedCents,
      minCents: minCents,
      maxCents: maxCents,
      certainty: AmountCertainty.range,
    );
  }

  final int expectedCents;
  final int minCents;
  final int maxCents;
  final AmountCertainty certainty;

  Map<String, Object?> toJson() => {
    'expectedCents': expectedCents,
    'minCents': minCents,
    'maxCents': maxCents,
    'certainty': certainty.name,
  };

  factory AmountPolicy.fromJson(Map<String, Object?> json) {
    final expectedCents = json['expectedCents']! as int;
    final minCents = json['minCents'] as int? ?? expectedCents;
    final maxCents = json['maxCents'] as int? ?? expectedCents;
    final certaintyName = json['certainty'];
    final certainty = certaintyName is String
        ? AmountCertainty.values.asNameMap()[certaintyName]
        : null;

    _validateRange(
      expectedCents: expectedCents,
      minCents: minCents,
      maxCents: maxCents,
    );
    return AmountPolicy._(
      expectedCents: expectedCents,
      minCents: minCents,
      maxCents: maxCents,
      certainty:
          certainty ??
          (minCents == maxCents
              ? AmountCertainty.fixed
              : AmountCertainty.range),
    );
  }

  static void _validateRange({
    required int expectedCents,
    required int minCents,
    required int maxCents,
  }) {
    if (expectedCents <= 0) {
      throw ArgumentError.value(expectedCents, 'expectedCents', '金额必须大于 0');
    }
    if (minCents <= 0 || minCents > expectedCents || maxCents < expectedCents) {
      throw ArgumentError('金额区间必须包含期望金额且均为正数');
    }
  }
}

final class PlannedFlowSpec {
  const PlannedFlowSpec({
    required this.id,
    required this.direction,
    required this.title,
    required this.amount,
    required this.timingCertainty,
    required this.commitment,
    this.categoryId,
    this.accountId,
    this.counterparty = '',
    this.expectedAt,
    this.expectedWindow,
    this.sourceRuleId,
    this.occurrenceKey,
  });

  final String id;
  final PlanDirection direction;
  final String title;
  final AmountPolicy amount;
  final TimingCertainty timingCertainty;
  final CommitmentKind commitment;
  final String? categoryId;
  final String? accountId;
  final String counterparty;
  final DateTime? expectedAt;
  final TimeWindow? expectedWindow;
  final String? sourceRuleId;
  final String? occurrenceKey;

  bool get hasKnownDate => expectedAt != null || expectedWindow != null;

  Map<String, Object?> toJson() => {
    'id': id,
    'direction': direction.name,
    'title': title,
    'amount': amount.toJson(),
    'timingCertainty': timingCertainty.name,
    'commitment': commitment.name,
    if (categoryId != null) 'categoryId': categoryId,
    if (accountId != null) 'accountId': accountId,
    'counterparty': counterparty,
    if (expectedAt != null) 'expectedAt': expectedAt!.toIso8601String(),
    if (expectedWindow != null) 'expectedWindow': expectedWindow!.toJson(),
    if (sourceRuleId != null) 'sourceRuleId': sourceRuleId,
    if (occurrenceKey != null) 'occurrenceKey': occurrenceKey,
  };

  factory PlannedFlowSpec.fromJson(Map<String, Object?> json) =>
      PlannedFlowSpec(
        id: json['id']! as String,
        direction: PlanDirection.values.byName(json['direction']! as String),
        title: json['title']! as String,
        amount: AmountPolicy.fromJson(json['amount']! as Map<String, Object?>),
        timingCertainty: TimingCertainty.values.byName(
          json['timingCertainty']! as String,
        ),
        commitment: CommitmentKind.values.byName(json['commitment']! as String),
        categoryId: json['categoryId'] as String?,
        accountId: json['accountId'] as String?,
        counterparty: json['counterparty'] as String? ?? '',
        expectedAt: _parseOptionalTime(json['expectedAt']),
        expectedWindow: TimeWindow.fromJson(json['expectedWindow']),
        sourceRuleId: json['sourceRuleId'] as String?,
        occurrenceKey: json['occurrenceKey'] as String?,
      );
}

final class RecurringRuleVersion {
  const RecurringRuleVersion({
    required this.effectiveFrom,
    required this.direction,
    required this.title,
    required this.amount,
    required this.recurrence,
    required this.timingCertainty,
    required this.commitment,
    this.categoryId,
    this.accountId,
    this.counterparty = '',
    this.autoDebit = false,
    this.endDate,
  });

  final DateTime effectiveFrom;
  final PlanDirection direction;
  final String title;
  final AmountPolicy amount;
  final RecurrenceSpec recurrence;
  final TimingCertainty timingCertainty;
  final CommitmentKind commitment;
  final String? categoryId;
  final String? accountId;
  final String counterparty;
  final bool autoDebit;
  final DateTime? endDate;

  Map<String, Object?> toJson() => {
    'effectiveFrom': effectiveFrom.toIso8601String(),
    'direction': direction.name,
    'title': title,
    'amount': amount.toJson(),
    'recurrence': recurrence.toJson(),
    'timingCertainty': timingCertainty.name,
    'commitment': commitment.name,
    if (categoryId != null) 'categoryId': categoryId,
    if (accountId != null) 'accountId': accountId,
    'counterparty': counterparty,
    'autoDebit': autoDebit,
    if (endDate != null) 'endDate': endDate!.toIso8601String(),
  };

  factory RecurringRuleVersion.fromJson(Map<String, Object?> json) =>
      RecurringRuleVersion(
        effectiveFrom: DateTime.parse(json['effectiveFrom']! as String),
        direction: PlanDirection.values.byName(json['direction']! as String),
        title: json['title']! as String,
        amount: AmountPolicy.fromJson(json['amount']! as Map<String, Object?>),
        recurrence: RecurrenceSpec.fromJson(
          json['recurrence']! as Map<String, Object?>,
        ),
        timingCertainty: TimingCertainty.values.byName(
          json['timingCertainty']! as String,
        ),
        commitment: CommitmentKind.values.byName(json['commitment']! as String),
        categoryId: json['categoryId'] as String?,
        accountId: json['accountId'] as String?,
        counterparty: json['counterparty'] as String? ?? '',
        autoDebit: json['autoDebit'] as bool? ?? false,
        endDate: _parseOptionalTime(json['endDate']),
      );
}

final class RecurringRule {
  const RecurringRule({
    required this.id,
    required this.anchorDate,
    required this.versions,
    this.stoppedFrom,
  });

  final String id;
  final DateTime anchorDate;
  final List<RecurringRuleVersion> versions;
  final DateTime? stoppedFrom;

  RecurringRuleVersion versionAt(DateTime at) {
    if (versions.isEmpty) throw StateError('周期规则没有版本');
    return versions.lastWhere(
      (version) => !version.effectiveFrom.isAfter(at),
      orElse: () => versions.first,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'anchorDate': anchorDate.toIso8601String(),
    'versions': versions.map((version) => version.toJson()).toList(),
    if (stoppedFrom != null) 'stoppedFrom': stoppedFrom!.toIso8601String(),
  };

  factory RecurringRule.fromJson(Map<String, Object?> json) {
    final versions = [
      for (final raw in json['versions']! as List<Object?>)
        RecurringRuleVersion.fromJson(raw! as Map<String, Object?>),
    ]..sort((a, b) => a.effectiveFrom.compareTo(b.effectiveFrom));
    return RecurringRule(
      id: json['id']! as String,
      anchorDate: DateTime.parse(json['anchorDate']! as String),
      versions: List.unmodifiable(versions),
      stoppedFrom: _parseOptionalTime(json['stoppedFrom']),
    );
  }
}

final class FutureFlow {
  const FutureFlow({
    required this.spec,
    required this.state,
    this.settledCents = 0,
  });

  final PlannedFlowSpec spec;
  final FutureFlowState state;
  final int settledCents;

  int get remainingCents {
    final remaining = spec.amount.expectedCents - settledCents;
    return remaining > 0 ? remaining : 0;
  }

  Map<String, Object?> toJson() => {
    'spec': spec.toJson(),
    'state': state.name,
    'settledCents': settledCents,
  };

  factory FutureFlow.fromJson(
    Map<String, Object?> json, {
    FutureFlowState state = FutureFlowState.planned,
  }) => FutureFlow(
    spec: PlannedFlowSpec.fromJson(json['spec']! as Map<String, Object?>),
    state: state,
    settledCents: json['settledCents'] as int? ?? 0,
  );
}

String recurringOccurrenceKey(String ruleId, DateTime occurrenceStart) =>
    '$ruleId@${occurrenceStart.toIso8601String()}';

String recurringFlowId(String ruleId, DateTime occurrenceStart) =>
    'future:${recurringOccurrenceKey(ruleId, occurrenceStart)}';

DateTime? _parseOptionalTime(Object? value) =>
    value is String ? DateTime.parse(value) : null;
