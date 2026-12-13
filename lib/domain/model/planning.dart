import 'time_window.dart';

enum PlanDirection { inflow, outflow }

/// 计划的类型：转移 / 收支 / 往来的归还腿。
///
/// 类型 × 时间 × 方式是唯一的分类轴，周期是方式，不进这个枚举。
/// 口径跟着类型走：只有收支类进收支合计，转移与归还的本金都不进。
enum PlanKind { expense, income, transfer, receivable, payable }

extension PlanKindGeometry on PlanKind {
  /// 流入 / 流出，由类型推出；转移没有方向。
  /// 旧字段已并入 [PlanKind]，这里只读，不再单独保存语义。
  PlanDirection? get direction => switch (this) {
    PlanKind.expense || PlanKind.payable => PlanDirection.outflow,
    PlanKind.income || PlanKind.receivable => PlanDirection.inflow,
    PlanKind.transfer => null,
  };

  /// 收支类：进收支合计；转移与归还腿的本金都不进。
  bool get isIncomeExpense =>
      this == PlanKind.expense || this == PlanKind.income;

  /// 往来的归还腿（应收 / 应付）：必须挂在欠条上，
  /// 金额里超出每期本金的部分是利息。
  bool get isAdvance => this == PlanKind.receivable || this == PlanKind.payable;
}

/// 旧数据只有方向：流入按收入、流出按支出恢复类型。
PlanKind planKindOfLegacyDirection(PlanDirection direction) =>
    direction == PlanDirection.inflow ? PlanKind.income : PlanKind.expense;

enum TimingCertainty { fixed, likely, unknown }

enum AmountCertainty { fixed, range, unknown }

enum CommitmentKind { committed, discretionary }

enum RecurrenceUnit { week, month, year }

enum FutureFlowState {
  planned,
  due,

  /// 首日已过、末日也过了仍未结清：到了该确认的时候。
  /// 只标记，不产生费用、不改口径、也不转往来。
  overdue,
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
    required this.kind,
    required this.title,
    required this.amount,
    required this.timingCertainty,
    required this.commitment,
    this.categoryId,
    this.accountId,
    this.fromAccountId,
    this.toAccountId,
    this.advanceId,
    this.principalCents,
    this.counterparty = '',
    this.expectedAt,
    this.expectedWindow,
    this.sourceRuleId,
    this.occurrenceKey,
  }) : assert(
         kind == PlanKind.transfer ||
             (fromAccountId == null && toAccountId == null),
         '只有资金转移使用双账户',
       ),
       assert(
         kind != PlanKind.transfer ||
             (fromAccountId != null &&
                 toAccountId != null &&
                 fromAccountId != toAccountId),
         '资金转移必须指定不同的转出与转入账户',
       ),
       assert(
         (kind == PlanKind.expense || kind == PlanKind.income) ||
             categoryId == null,
         '只有收支类可以有类目',
       ),
       assert(
         kind != PlanKind.expense && kind != PlanKind.income ||
             advanceId == null,
         '收支类不能挂欠条',
       ),
       assert(
         kind != PlanKind.receivable && kind != PlanKind.payable ||
             advanceId != null,
         '应收 / 应付期次必须挂欠条',
       ),
       assert(
         principalCents == null ||
             ((kind == PlanKind.receivable || kind == PlanKind.payable) &&
                 // ignore: unnecessary_cast
                 (principalCents as int) > 0),
         '每期本金只属于应收 / 应付，且必须大于 0；不超过期次金额由用例层校验',
       );

  final String id;
  final PlanKind kind;
  final String title;
  final AmountPolicy amount;
  final TimingCertainty timingCertainty;
  final CommitmentKind commitment;

  /// 类目，仅收支类允许。
  final String? categoryId;

  /// 单账户：支出 / 应付是付款账户，收入 / 应收是到账账户。
  /// 转移不用它。
  final String? accountId;

  /// 转出账户、转入账户，仅转移使用，都必须指定且不同。
  final String? fromAccountId;
  final String? toAccountId;

  /// 挂的欠条。应收 / 应付必填；转移可挂内部欠条（逐期补回）。
  final String? advanceId;

  /// 每期本金，仅应收 / 应付。为空表示整笔都是本金（如免息分期）；
  /// 金额减本金是利息：应付的利息进支出，应收的利息进收入。
  final int? principalCents;
  final String counterparty;
  final DateTime? expectedAt;
  final TimeWindow? expectedWindow;
  final String? sourceRuleId;
  final String? occurrenceKey;

  /// 流入 / 流出，由 [kind] 推出；转移没有方向。
  PlanDirection? get direction => kind.direction;

  bool get hasKnownDate => expectedAt != null || expectedWindow != null;

  /// 这一期的归还里冲本金的部分。没声明每期本金时整笔都是本金。
  int principalOf(int remainingCents) {
    final declared = principalCents;
    if (declared == null || declared > remainingCents) return remainingCents;
    return declared;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    // direction 仅为旧版本写出；新版本一律以 kind 为准。
    if (direction != null) 'direction': direction!.name,
    'kind': kind.name,
    'title': title,
    'amount': amount.toJson(),
    'timingCertainty': timingCertainty.name,
    'commitment': commitment.name,
    if (categoryId != null) 'categoryId': categoryId,
    if (accountId != null) 'accountId': accountId,
    if (fromAccountId != null) 'fromAccountId': fromAccountId,
    if (toAccountId != null) 'toAccountId': toAccountId,
    if (advanceId != null) 'advanceId': advanceId,
    if (principalCents != null) 'principalCents': principalCents,
    'counterparty': counterparty,
    if (expectedAt != null) 'expectedAt': expectedAt!.toIso8601String(),
    if (expectedWindow != null) 'expectedWindow': expectedWindow!.toJson(),
    if (sourceRuleId != null) 'sourceRuleId': sourceRuleId,
    if (occurrenceKey != null) 'occurrenceKey': occurrenceKey,
  };

  factory PlannedFlowSpec.fromJson(Map<String, Object?> json) {
    final kindName = json['kind'];
    final kind = kindName is String
        ? PlanKind.values.byName(kindName)
        : planKindOfLegacyDirection(
            PlanDirection.values.byName(json['direction']! as String),
          );
    return PlannedFlowSpec(
      id: json['id']! as String,
      kind: kind,
      title: json['title']! as String,
      amount: AmountPolicy.fromJson(json['amount']! as Map<String, Object?>),
      timingCertainty: TimingCertainty.values.byName(
        json['timingCertainty']! as String,
      ),
      commitment: CommitmentKind.values.byName(json['commitment']! as String),
      categoryId: json['categoryId'] as String?,
      accountId: json['accountId'] as String?,
      fromAccountId: json['fromAccountId'] as String?,
      toAccountId: json['toAccountId'] as String?,
      advanceId: json['advanceId'] as String?,
      principalCents: json['principalCents'] as int?,
      counterparty: json['counterparty'] as String? ?? '',
      expectedAt: _parseOptionalTime(json['expectedAt']),
      expectedWindow: TimeWindow.fromJson(json['expectedWindow']),
      sourceRuleId: json['sourceRuleId'] as String?,
      occurrenceKey: json['occurrenceKey'] as String?,
    );
  }
}

final class RecurringRuleVersion {
  const RecurringRuleVersion({
    required this.effectiveFrom,
    required this.kind,
    required this.title,
    required this.amount,
    required this.recurrence,
    required this.timingCertainty,
    required this.commitment,
    this.categoryId,
    this.accountId,
    this.fromAccountId,
    this.toAccountId,
    this.advanceId,
    this.principalCents,
    this.counterparty = '',
    this.autoDebit = false,
    this.endDate,
    this.windowDays = 0,
    this.sourceTxnId,
  }) : assert(
         kind == PlanKind.transfer ||
             (fromAccountId == null && toAccountId == null),
         '只有资金转移使用双账户',
       ),
       assert(
         kind != PlanKind.transfer ||
             (fromAccountId != null &&
                 toAccountId != null &&
                 fromAccountId != toAccountId),
         '资金转移必须指定不同的转出与转入账户',
       ),
       assert(
         (kind == PlanKind.expense || kind == PlanKind.income) ||
             categoryId == null,
         '只有收支类可以有类目',
       ),
       assert(
         kind != PlanKind.expense && kind != PlanKind.income ||
             advanceId == null,
         '收支类不能挂欠条',
       ),
       assert(
         kind != PlanKind.receivable && kind != PlanKind.payable ||
             advanceId != null,
         '应收 / 应付期次必须挂欠条',
       ),
       assert(
         principalCents == null ||
             ((kind == PlanKind.receivable || kind == PlanKind.payable) &&
                 // ignore: unnecessary_cast
                 (principalCents as int) > 0),
         '每期本金只属于应收 / 应付，且必须大于 0；不超过期次金额由用例层校验',
       );

  final DateTime effectiveFrom;
  final PlanKind kind;
  final String title;
  final AmountPolicy amount;
  final RecurrenceSpec recurrence;
  final TimingCertainty timingCertainty;
  final CommitmentKind commitment;

  /// 类目，仅收支类允许。
  final String? categoryId;

  /// 单账户：支出 / 应付是付款账户，收入 / 应收是到账账户。转移不用它。
  final String? accountId;

  /// 转出账户、转入账户，仅转移使用，都必须指定且不同。
  final String? fromAccountId;
  final String? toAccountId;

  /// 挂的欠条。应收 / 应付必填；转移可挂内部欠条（逐期补回）。
  final String? advanceId;

  /// 每期本金，仅应收 / 应付。为空表示整笔都是本金；
  /// 金额减本金是利息：应付的利息进支出，应收的利息进收入。
  final int? principalCents;
  final String counterparty;
  final bool autoDebit;
  final DateTime? endDate;

  /// 浮动天数：0 = 一个点（首日当天）；N = 首日到首日 + N 天之间。
  /// 期次身份仍是 ruleId@首日，浮动天数不参与身份，
  /// 改它不会让已有的跳过、取消、关联失效。
  final int windowDays;

  /// 来源流水的 id。从流水详情「记为周期性」创建时回填，
  /// 用于在详情里显示这条流水已经挂了周期规则、避免重复创建。
  final String? sourceTxnId;

  /// 流入 / 流出，由 [kind] 推出；转移没有方向。
  PlanDirection? get direction => kind.direction;

  Map<String, Object?> toJson() => {
    'effectiveFrom': effectiveFrom.toIso8601String(),
    // direction 仅为旧版本写出；新版本一律以 kind 为准。
    if (direction != null) 'direction': direction!.name,
    'kind': kind.name,
    'title': title,
    'amount': amount.toJson(),
    'recurrence': recurrence.toJson(),
    'timingCertainty': timingCertainty.name,
    'commitment': commitment.name,
    if (categoryId != null) 'categoryId': categoryId,
    if (accountId != null) 'accountId': accountId,
    if (fromAccountId != null) 'fromAccountId': fromAccountId,
    if (toAccountId != null) 'toAccountId': toAccountId,
    if (advanceId != null) 'advanceId': advanceId,
    if (principalCents != null) 'principalCents': principalCents,
    'counterparty': counterparty,
    'autoDebit': autoDebit,
    if (endDate != null) 'endDate': endDate!.toIso8601String(),
    if (windowDays != 0) 'windowDays': windowDays,
    if (sourceTxnId != null) 'sourceTxnId': sourceTxnId,
  };

  factory RecurringRuleVersion.fromJson(Map<String, Object?> json) {
    final kindName = json['kind'];
    final kind = kindName is String
        ? PlanKind.values.byName(kindName)
        : planKindOfLegacyDirection(
            PlanDirection.values.byName(json['direction']! as String),
          );
    return RecurringRuleVersion(
      effectiveFrom: DateTime.parse(json['effectiveFrom']! as String),
      kind: kind,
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
      fromAccountId: json['fromAccountId'] as String?,
      toAccountId: json['toAccountId'] as String?,
      advanceId: json['advanceId'] as String?,
      principalCents: json['principalCents'] as int?,
      counterparty: json['counterparty'] as String? ?? '',
      autoDebit: json['autoDebit'] as bool? ?? false,
      endDate: _parseOptionalTime(json['endDate']),
      windowDays: json['windowDays'] as int? ?? 0,
      sourceTxnId: json['sourceTxnId'] as String?,
    );
  }
}

final class RecurringRule {
  const RecurringRule({
    required this.id,
    required this.anchorDate,
    required this.versions,
    this.stoppedFrom,
    this.planId,
  });

  final String id;
  final DateTime anchorDate;
  final List<RecurringRuleVersion> versions;
  final DateTime? stoppedFrom;

  /// 归属的专项目标，派生值；全部期次跟随规则。
  final String? planId;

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
    if (planId != null) 'planId': planId,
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
      planId: json['planId'] as String?,
    );
  }
}

final class FutureFlow {
  const FutureFlow({
    required this.spec,
    required this.state,
    this.settledCents = 0,
    this.planId,
  });

  final PlannedFlowSpec spec;
  final FutureFlowState state;
  final int settledCents;

  /// 归属的专项目标，派生值：一次性收支看自身，规则期次跟随规则。
  final String? planId;

  int get remainingCents {
    final remaining = spec.amount.expectedCents - settledCents;
    return remaining > 0 ? remaining : 0;
  }

  Map<String, Object?> toJson() => {
    'spec': spec.toJson(),
    'state': state.name,
    'settledCents': settledCents,
    if (planId != null) 'planId': planId,
  };

  factory FutureFlow.fromJson(
    Map<String, Object?> json, {
    FutureFlowState state = FutureFlowState.planned,
  }) => FutureFlow(
    spec: PlannedFlowSpec.fromJson(json['spec']! as Map<String, Object?>),
    state: state,
    settledCents: json['settledCents'] as int? ?? 0,
    planId: json['planId'] as String?,
  );
}

String recurringOccurrenceKey(String ruleId, DateTime occurrenceStart) =>
    '$ruleId@${occurrenceStart.toIso8601String()}';

String recurringFlowId(String ruleId, DateTime occurrenceStart) =>
    'future:${recurringOccurrenceKey(ruleId, occurrenceStart)}';

DateTime? _parseOptionalTime(Object? value) =>
    value is String ? DateTime.parse(value) : null;
