import 'plan_budget.dart';

/// 一笔存入 / 调出的钱是从哪一块调出来的。只用于审计，不参与金额守恒。
enum PlanSavingSourceKind {
  /// 自由资金（没有指定更细的来源）。
  freeFunds,

  /// 某个支出预算的未分配额度。
  budget,

  /// 某一期收入（flow id 指向计划收入节点或其期次）。
  incomeOccurrence,

  /// 某个账户转入。
  account,

  /// 目标创建时的期初留存。
  opening,

  /// 旧记录没有来源。
  unspecified,
}

final class PlanSavingSource {
  const PlanSavingSource(this.kind, {this.refId});

  const PlanSavingSource.freeFunds() : this(PlanSavingSourceKind.freeFunds);

  const PlanSavingSource.opening() : this(PlanSavingSourceKind.opening);

  const PlanSavingSource.unspecified()
    : this(PlanSavingSourceKind.unspecified);

  final PlanSavingSourceKind kind;
  final String? refId;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    if (refId != null) 'refId': refId,
  };

  factory PlanSavingSource.fromJson(Map<String, Object?> json) {
    final kind =
        PlanSavingSourceKind.values.asNameMap()[json['kind']] ??
        PlanSavingSourceKind.unspecified;
    return PlanSavingSource(kind, refId: json['refId'] as String?);
  }
}

/// 这笔明细是手记的还是自动划扣的。
enum PlanSavingTrigger { manual, auto, opening }

/// 目标账户的一条存入 / 调出明细。已攒金额是这些明细的合计。
final class PlanSavingRecord {
  PlanSavingRecord({
    required this.id,
    required this.goalId,
    required this.deltaCents,
    required DateTime occurredOn,
    this.source = const PlanSavingSource.unspecified(),
    this.trigger = PlanSavingTrigger.manual,
    this.ledgerTxnId,
    this.note,
  }) : occurredOn = planBudgetDay(occurredOn);

  final String id;
  final String goalId;

  /// 正数是存入，负数是调出。
  final int deltaCents;
  final DateTime occurredOn;
  final PlanSavingSource source;
  final PlanSavingTrigger trigger;

  /// 伴随真实账户转账时挂对应的流水；纯逻辑调拨为空。
  final String? ledgerTxnId;
  final String? note;

  bool get isDeposit => deltaCents > 0;

  int get amountCents => deltaCents.abs();

  Map<String, Object?> toJson() => {
    'id': id,
    'goalId': goalId,
    'deltaCents': deltaCents,
    'occurredOn': occurredOn.toIso8601String(),
    'source': source.toJson(),
    'trigger': trigger.name,
    if (ledgerTxnId != null) 'ledgerTxnId': ledgerTxnId,
    if (note != null) 'note': note,
  };

  factory PlanSavingRecord.fromJson(Map<String, Object?> json) =>
      PlanSavingRecord(
        id: json['id']! as String,
        goalId: json['goalId']! as String,
        deltaCents: json['deltaCents']! as int,
        occurredOn: DateTime.parse(json['occurredOn']! as String),
        source: PlanSavingSource.fromJson(
          json['source'] as Map<String, Object?>? ?? const {},
        ),
        trigger:
            PlanSavingTrigger.values.asNameMap()[json['trigger']] ??
            PlanSavingTrigger.manual,
        ledgerTxnId: json['ledgerTxnId'] as String?,
        note: json['note'] as String?,
      );
}

/// 各目标账户的存入明细账。已攒金额由明细合计得出，不再有第二个来源。
final class PlanSavingLedger {
  PlanSavingLedger(Map<String, List<PlanSavingRecord>> byGoal)
    : _byGoal = Map<String, List<PlanSavingRecord>>.unmodifiable({
        for (final entry in byGoal.entries)
          entry.key: List<PlanSavingRecord>.unmodifiable(
            [...entry.value]..sort((a, b) {
              final byDay = a.occurredOn.compareTo(b.occurredOn);
              return byDay != 0 ? byDay : a.id.compareTo(b.id);
            }),
          ),
      });

  static final PlanSavingLedger empty = PlanSavingLedger(const {});

  final Map<String, List<PlanSavingRecord>> _byGoal;

  Map<String, List<PlanSavingRecord>> get byGoal => _byGoal;

  List<PlanSavingRecord> recordsOf(String goalId) =>
      _byGoal[goalId] ?? const <PlanSavingRecord>[];

  /// 某个目标已攒金额：存入减调出，不为负。
  int savedCentsOf(String goalId) {
    var total = 0;
    for (final record in recordsOf(goalId)) {
      total += record.deltaCents;
    }
    return total < 0 ? 0 : total;
  }

  Map<String, int> get savedByGoal => {
    for (final goalId in _byGoal.keys) goalId: savedCentsOf(goalId),
  };

  Iterable<PlanSavingRecord> get all sync* {
    for (final records in _byGoal.values) {
      yield* records;
    }
  }
}
