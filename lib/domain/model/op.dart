import 'budget.dart';
import 'budget_transfer.dart';
import 'category.dart';
import 'draft.dart';
import 'funding_allocation.dart';
import 'payment_method.dart';
import 'party.dart';
import 'ledger_view.dart';
import 'plan.dart';
import 'plan_budget.dart';
import 'plan_semantics.dart';
import 'plan_saving.dart';
import 'pool_deficit.dart';
import 'plan_recurrence.dart';
import 'plan_funding.dart';
import 'internal_loan.dart';
import 'plan_migration.dart';
import 'planning.dart';
import 'smart_repayment_plan.dart';
import 'wechat_transfer.dart';

/// op 结构版本。语义只增不改。
const int opFormatVersion = 1;

enum OpKind {
  rawCaptured,
  rawPurged,
  parsed,
  fieldLocked,
  transferConfirmed,
  transferRejected,
  accountClaimed,
  accountMerged,
  accountDeleted,
  txnDeleted,
  txnRestored,
  txnReviewCompleted,
  adjustmentAdded,
  borrowed,
  borrowRepaid,
  importBatchRecorded,
  txnAdded,
  transferAdded,
  txnTransferMarked,
  txnMergeConfirmed,
  txnMergeRejected,
  txnMergeSplit,
  pathLinked,
  pathRejected,
  wechatTransferEvent,
  wechatTransferMatched,
  wechatTransferAccountAssigned,
  wechatTransferIgnored,
  wechatTransferHandled,
  categoryAdded,
  categoryRenamed,
  categoryArchived,
  categoryIconChanged,
  borrowClaimed,
  borrowLossEstimated,
  borrowWrittenOff,
  borrowCancelled,
  partyAdded,
  partyRenamed,
  partyArchived,
  smartRepaymentPlanConfigured,
  smartRepaymentRecorded,
  smartRepaymentChargeMoved,
  recurringRuleCreated,
  recurringRuleRevised,
  recurringRuleStopped,
  futureFlowAdded,
  futureFlowSkipped,
  futureFlowSkipUndone,
  futureFlowCancelled,
  futureFlowDeleted,
  futureFlowSettlementLinked,
  futureFlowSettlementUnlinked,
  budgetPlanCreated,
  budgetPlanRevised,
  budgetPlanClosed,
  budgetTransferAdded,
  budgetTransferSettled,
  budgetTransferForgiven,
  planCreated,
  planRevised,
  planClosed,
  planPaused,
  planResumed,
  planDeleted,
  planMemberMoved,
  planSavedAdjusted,
  planBudgetNodeCreated,
  planBudgetNodeRevised,
  planBudgetOwnShareChanged,
  planBudgetAllocationsRebalanced,
  planBudgetNodeClosed,
  planBudgetNodeReopened,
  planBudgetNodeMoved,
  planBudgetNodeDeleted,
  planSemanticsChanged,
  planRecurrenceRuleCreated,
  planRecurrenceRuleRevised,
  planRecurrenceRuleStopped,
  planRecurrenceRuleDeleted,
  planRecurrenceMaterialized,
  planFundingNeedCreated,
  accountFundsReserved,
  accountFundsReleased,
  incomeCoverageAdded,
  incomeCoverageWithdrawn,
  planFundingSettlementConfirmed,
  planFundingSettlementRevoked,
  internalLoanOpened,
  internalLoanRepaid,
  internalLoanForgiven,
  planMigrationLinkRecorded,
  fundingAllocationCreated,
  fundingAllocationRevoked,
  totalFundsBaselineSet,
  incomeLeverageLimitSet,
  poolDeficitHandled,
}

/// 证据层的一步。只追加，不可修改。
sealed class Op {
  const Op({
    required this.id,
    required this.deviceId,
    required this.recordedAt,
  });

  final String id;
  final String deviceId;
  final DateTime recordedAt;

  OpKind get kind;

  Map<String, Object?> fields();

  Map<String, Object?> toJson() => {
    'format': opFormatVersion,
    'kind': kind.name,
    'id': id,
    'deviceId': deviceId,
    'recordedAt': recordedAt.toIso8601String(),
    ...fields(),
  };

  static Op fromJson(Map<String, Object?> json) {
    if (json['format'] != opFormatVersion) {
      throw const FormatException('不支持的 op 格式版本');
    }
    final name = json['kind'];
    final kind = name is String ? OpKind.values.asNameMap()[name] : null;
    if (kind == null) throw const FormatException('未知的 op 类型');
    return switch (kind) {
      OpKind.rawCaptured => RawCaptured.fromJson(json),
      OpKind.rawPurged => RawPurged.fromJson(json),
      OpKind.parsed => Parsed.fromJson(json),
      OpKind.fieldLocked => FieldLocked.fromJson(json),
      OpKind.transferConfirmed => TransferConfirmed.fromJson(json),
      OpKind.transferRejected => TransferRejected.fromJson(json),
      OpKind.accountClaimed => AccountClaimed.fromJson(json),
      OpKind.accountMerged => AccountMerged.fromJson(json),
      OpKind.accountDeleted => AccountDeleted.fromJson(json),
      OpKind.txnDeleted => TxnDeleted.fromJson(json),
      OpKind.txnRestored => TxnRestored.fromJson(json),
      OpKind.txnReviewCompleted => TxnReviewCompleted.fromJson(json),
      OpKind.adjustmentAdded => AdjustmentAdded.fromJson(json),
      OpKind.borrowed => Borrowed.fromJson(json),
      OpKind.borrowRepaid => BorrowRepaid.fromJson(json),
      OpKind.importBatchRecorded => ImportBatchRecorded.fromJson(json),
      OpKind.txnAdded => TxnAdded.fromJson(json),
      OpKind.transferAdded => TransferAdded.fromJson(json),
      OpKind.txnTransferMarked => TxnTransferMarked.fromJson(json),
      OpKind.txnMergeConfirmed => TxnMergeConfirmed.fromJson(json),
      OpKind.txnMergeRejected => TxnMergeRejected.fromJson(json),
      OpKind.txnMergeSplit => TxnMergeSplit.fromJson(json),
      OpKind.pathLinked => PathLinked.fromJson(json),
      OpKind.pathRejected => PathRejected.fromJson(json),
      OpKind.wechatTransferEvent => WechatTransferEvent.fromJson(json),
      OpKind.wechatTransferMatched => WechatTransferMatched.fromJson(json),
      OpKind.wechatTransferAccountAssigned =>
        WechatTransferAccountAssigned.fromJson(json),
      OpKind.wechatTransferIgnored => WechatTransferIgnored.fromJson(json),
      OpKind.wechatTransferHandled => WechatTransferHandled.fromJson(json),
      OpKind.categoryAdded => CategoryAdded.fromJson(json),
      OpKind.categoryRenamed => CategoryRenamed.fromJson(json),
      OpKind.categoryArchived => CategoryArchived.fromJson(json),
      OpKind.categoryIconChanged => CategoryIconChanged.fromJson(json),
      OpKind.borrowClaimed => BorrowClaimed.fromJson(json),
      OpKind.borrowLossEstimated => BorrowLossEstimated.fromJson(json),
      OpKind.borrowWrittenOff => BorrowWrittenOff.fromJson(json),
      OpKind.borrowCancelled => BorrowCancelled.fromJson(json),
      OpKind.partyAdded => PartyAdded.fromJson(json),
      OpKind.partyRenamed => PartyRenamed.fromJson(json),
      OpKind.partyArchived => PartyArchived.fromJson(json),
      OpKind.smartRepaymentPlanConfigured =>
        SmartRepaymentPlanConfigured.fromJson(json),
      OpKind.smartRepaymentRecorded => SmartRepaymentRecorded.fromJson(json),
      OpKind.smartRepaymentChargeMoved => SmartRepaymentChargeMoved.fromJson(
        json,
      ),
      OpKind.recurringRuleCreated => RecurringRuleCreated.fromJson(json),
      OpKind.recurringRuleRevised => RecurringRuleRevised.fromJson(json),
      OpKind.recurringRuleStopped => RecurringRuleStopped.fromJson(json),
      OpKind.futureFlowAdded => FutureFlowAdded.fromJson(json),
      OpKind.futureFlowSkipped => FutureFlowSkipped.fromJson(json),
      OpKind.futureFlowSkipUndone => FutureFlowSkipUndone.fromJson(json),
      OpKind.futureFlowCancelled => FutureFlowCancelled.fromJson(json),
      OpKind.futureFlowDeleted => FutureFlowDeleted.fromJson(json),
      OpKind.futureFlowSettlementLinked => FutureFlowSettlementLinked.fromJson(
        json,
      ),
      OpKind.futureFlowSettlementUnlinked =>
        FutureFlowSettlementUnlinked.fromJson(json),
      OpKind.budgetPlanCreated => BudgetPlanCreated.fromJson(json),
      OpKind.budgetPlanRevised => BudgetPlanRevised.fromJson(json),
      OpKind.budgetPlanClosed => BudgetPlanClosed.fromJson(json),
      OpKind.budgetTransferAdded => BudgetTransferAdded.fromJson(json),
      OpKind.budgetTransferSettled => BudgetTransferSettled.fromJson(json),
      OpKind.budgetTransferForgiven => BudgetTransferForgiven.fromJson(json),
      OpKind.planCreated => PlanCreated.fromJson(json),
      OpKind.planRevised => PlanRevised.fromJson(json),
      OpKind.planClosed => PlanClosed.fromJson(json),
      OpKind.planPaused => PlanPaused.fromJson(json),
      OpKind.planResumed => PlanResumed.fromJson(json),
      OpKind.planDeleted => PlanDeleted.fromJson(json),
      OpKind.planMemberMoved => PlanMemberMoved.fromJson(json),
      OpKind.planSavedAdjusted => PlanSavedAdjusted.fromJson(json),
      OpKind.planBudgetNodeCreated => PlanBudgetNodeCreated.fromJson(json),
      OpKind.planBudgetNodeRevised => PlanBudgetNodeRevised.fromJson(json),
      OpKind.planBudgetOwnShareChanged => PlanBudgetOwnShareChanged.fromJson(
        json,
      ),
      OpKind.planBudgetAllocationsRebalanced =>
        PlanBudgetAllocationsRebalanced.fromJson(json),
      OpKind.planBudgetNodeClosed => PlanBudgetNodeClosed.fromJson(json),
      OpKind.planBudgetNodeReopened => PlanBudgetNodeReopened.fromJson(json),
      OpKind.planBudgetNodeMoved => PlanBudgetNodeMoved.fromJson(json),
      OpKind.planBudgetNodeDeleted => PlanBudgetNodeDeleted.fromJson(json),
      OpKind.planSemanticsChanged => PlanSemanticsChanged.fromJson(json),
      OpKind.planRecurrenceRuleCreated => PlanRecurrenceRuleCreated.fromJson(
        json,
      ),
      OpKind.planRecurrenceRuleRevised => PlanRecurrenceRuleRevised.fromJson(
        json,
      ),
      OpKind.planRecurrenceRuleStopped => PlanRecurrenceRuleStopped.fromJson(
        json,
      ),
      OpKind.planRecurrenceRuleDeleted => PlanRecurrenceRuleDeleted.fromJson(
        json,
      ),
      OpKind.planRecurrenceMaterialized => PlanRecurrenceMaterialized.fromJson(
        json,
      ),
      OpKind.planFundingNeedCreated => PlanFundingNeedCreated.fromJson(json),
      OpKind.accountFundsReserved => AccountFundsReserved.fromJson(json),
      OpKind.accountFundsReleased => AccountFundsReleasedOp.fromJson(json),
      OpKind.incomeCoverageAdded => IncomeCoverageAdded.fromJson(json),
      OpKind.incomeCoverageWithdrawn => IncomeCoverageWithdrawn.fromJson(json),
      OpKind.planFundingSettlementConfirmed =>
        PlanFundingSettlementConfirmed.fromJson(json),
      OpKind.planFundingSettlementRevoked =>
        PlanFundingSettlementRevoked.fromJson(json),
      OpKind.internalLoanOpened => InternalLoanOpened.fromJson(json),
      OpKind.internalLoanRepaid => InternalLoanRepaid.fromJson(json),
      OpKind.internalLoanForgiven => InternalLoanForgiven.fromJson(json),
      OpKind.planMigrationLinkRecorded => PlanMigrationLinkRecorded.fromJson(
        json,
      ),
      OpKind.fundingAllocationCreated => FundingAllocationCreated.fromJson(
        json,
      ),
      OpKind.fundingAllocationRevoked => FundingAllocationRevoked.fromJson(
        json,
      ),
      OpKind.totalFundsBaselineSet => TotalFundsBaselineSet.fromJson(json),
      OpKind.incomeLeverageLimitSet => IncomeLeverageLimitSet.fromJson(json),
      OpKind.poolDeficitHandled => PoolDeficitHandled.fromJson(json),
    };
  }
}

DateTime _time(Map<String, Object?> json, String key) =>
    DateTime.parse(json[key]! as String);

DateTime? _optionalTime(Map<String, Object?> json, String key) =>
    json[key] == null ? null : DateTime.parse(json[key]! as String);

List<String> _strings(Object? raw) =>
    (raw as List<Object?>? ?? const []).cast<String>();

final class RawCaptured extends Op {
  const RawCaptured({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.source,
    required this.payload,
    required this.occurredAt,
    required this.meta,
    this.purged = false,
    this.payloadHash,
  });

  final CaptureKind source;

  /// 原样文本，解析器升级后重放用。保留期到后由 [RawPurged] 清空。
  final String payload;
  final DateTime? occurredAt;
  final Map<String, String> meta;

  /// 原文已经按保留期清理，[payload] 与 [meta] 为空。
  /// 只用于折叠后的内存对象；落盘时改写 `RawCaptured` 行即可。
  final bool purged;

  /// 清理前原文的 SHA-256；未清理时为空。
  final String? payloadHash;

  @override
  OpKind get kind => OpKind.rawCaptured;

  @override
  Map<String, Object?> fields() => {
    'source': source.name,
    'payload': payload,
    'occurredAt': occurredAt?.toIso8601String(),
    'meta': meta,
    if (purged) 'purged': true,
    if (payloadHash != null) 'payloadHash': payloadHash,
  };

  RawCaptured copyWith({
    String? payload,
    Map<String, String>? meta,
    bool? purged,
    String? payloadHash,
  }) => RawCaptured(
    id: id,
    deviceId: deviceId,
    recordedAt: recordedAt,
    source: source,
    payload: payload ?? this.payload,
    occurredAt: occurredAt,
    meta: meta ?? this.meta,
    purged: purged ?? this.purged,
    payloadHash: payloadHash ?? this.payloadHash,
  );

  factory RawCaptured.fromJson(Map<String, Object?> json) => RawCaptured(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    source: CaptureKind.values.byName(json['source']! as String),
    payload: json['payload']! as String,
    occurredAt: json['occurredAt'] == null ? null : _time(json, 'occurredAt'),
    meta: (json['meta'] as Map<Object?, Object?>? ?? const {}).map(
      (k, v) => MapEntry(k! as String, v! as String),
    ),
    purged: json['purged'] as bool? ?? false,
    payloadHash: json['payloadHash'] as String?,
  );
}

/// 采集原文已到保留期：折叠后清空原文与元数据，只留哈希与解析结果。
/// 落盘时配合一次 op_log 重写，把原始 `RawCaptured` 行替换成脱敏版本。
final class RawPurged extends Op {
  const RawPurged({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.rawId,
    required this.payloadHash,
  });

  final String rawId;
  final String payloadHash;

  @override
  OpKind get kind => OpKind.rawPurged;

  @override
  Map<String, Object?> fields() => {'rawId': rawId, 'payloadHash': payloadHash};

  factory RawPurged.fromJson(Map<String, Object?> json) => RawPurged(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    rawId: json['rawId']! as String,
    payloadHash: json['payloadHash']! as String,
  );
}

final class Parsed extends Op {
  const Parsed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.rawId,
    required this.parserVersion,
    required this.drafts,
    required this.issues,
    this.paymentMethod,
    this.paymentOutcome,
  });

  final String rawId;
  final int parserVersion;
  final List<TxnDraft> drafts;
  final List<ParseIssue> issues;

  /// 付款方式观察；只随 Parsed 保存，不生成流水。
  final PaymentMethodObservation? paymentMethod;

  /// 支付尝试的成功 / 取消结果；只用来维护已识别的账户。
  final PaymentOutcomeObservation? paymentOutcome;

  @override
  OpKind get kind => OpKind.parsed;

  @override
  Map<String, Object?> fields() => {
    'rawId': rawId,
    'parserVersion': parserVersion,
    'drafts': drafts.map((d) => d.toJson()).toList(),
    'issues': issues.map((i) => i.toJson()).toList(),
    if (paymentMethod != null) 'paymentMethod': paymentMethod!.toJson(),
    if (paymentOutcome != null) 'paymentOutcome': paymentOutcome!.toJson(),
  };

  factory Parsed.fromJson(Map<String, Object?> json) => Parsed(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    rawId: json['rawId']! as String,
    parserVersion: json['parserVersion']! as int,
    drafts: (json['drafts']! as List<Object?>)
        .map((d) => TxnDraft.fromJson(d! as Map<String, Object?>))
        .toList(),
    issues: (json['issues']! as List<Object?>)
        .map((i) => ParseIssue.fromJson(i! as Map<String, Object?>))
        .toList(),
    paymentMethod: json['paymentMethod'] == null
        ? null
        : PaymentMethodObservation.fromJson(
            json['paymentMethod']! as Map<String, Object?>,
          ),
    paymentOutcome: json['paymentOutcome'] == null
        ? null
        : PaymentOutcomeObservation.fromJson(
            json['paymentOutcome']! as Map<String, Object?>,
          ),
  );
}

final class FieldLocked extends Op {
  const FieldLocked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnId,
    required this.field,
    required this.value,
  });

  final String txnId;
  final String field;
  final Object? value;

  @override
  OpKind get kind => OpKind.fieldLocked;

  @override
  Map<String, Object?> fields() => {
    'txnId': txnId,
    'field': field,
    'value': value,
  };

  factory FieldLocked.fromJson(Map<String, Object?> json) => FieldLocked(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    txnId: json['txnId']! as String,
    field: json['field']! as String,
    value: json['value'],
  );
}

final class TransferConfirmed extends Op {
  const TransferConfirmed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnIds,
  });

  final List<String> txnIds;

  @override
  OpKind get kind => OpKind.transferConfirmed;

  @override
  Map<String, Object?> fields() => {'txnIds': txnIds};

  factory TransferConfirmed.fromJson(Map<String, Object?> json) =>
      TransferConfirmed(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnIds: _strings(json['txnIds']),
      );
}

final class TransferRejected extends Op {
  const TransferRejected({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnIds,
  });

  final List<String> txnIds;

  @override
  OpKind get kind => OpKind.transferRejected;

  @override
  Map<String, Object?> fields() => {'txnIds': txnIds};

  factory TransferRejected.fromJson(Map<String, Object?> json) =>
      TransferRejected(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnIds: _strings(json['txnIds']),
      );
}

final class AccountClaimed extends Op {
  const AccountClaimed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.accountId,
    required this.name,
    required this.type,
    required this.openingBalanceCents,
  });

  final String accountId;
  final String name;
  final AccountType type;
  final int openingBalanceCents;

  @override
  OpKind get kind => OpKind.accountClaimed;

  @override
  Map<String, Object?> fields() => {
    'accountId': accountId,
    'name': name,
    'type': type.name,
    'openingBalanceCents': openingBalanceCents,
  };

  factory AccountClaimed.fromJson(Map<String, Object?> json) => AccountClaimed(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    accountId: json['accountId']! as String,
    name: json['name']! as String,
    type: AccountType.values.byName(json['type']! as String),
    openingBalanceCents: json['openingBalanceCents']! as int,
  );
}

final class AccountMerged extends Op {
  const AccountMerged({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.fromAccountId,
    required this.intoAccountId,
  });

  final String fromAccountId;
  final String intoAccountId;

  @override
  OpKind get kind => OpKind.accountMerged;

  @override
  Map<String, Object?> fields() => {
    'fromAccountId': fromAccountId,
    'intoAccountId': intoAccountId,
  };

  factory AccountMerged.fromJson(Map<String, Object?> json) => AccountMerged(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    fromAccountId: json['fromAccountId']! as String,
    intoAccountId: json['intoAccountId']! as String,
  );
}

/// 删除一个没有流水的账户。之后再注册同名账户时以新的 AccountClaimed
/// 为准，删除标记会被它覆盖。
final class AccountDeleted extends Op {
  const AccountDeleted({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.accountId,
  });

  final String accountId;

  @override
  OpKind get kind => OpKind.accountDeleted;

  @override
  Map<String, Object?> fields() => {'accountId': accountId};

  factory AccountDeleted.fromJson(Map<String, Object?> json) => AccountDeleted(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    accountId: json['accountId']! as String,
  );
}

final class TxnDeleted extends Op {
  const TxnDeleted({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnId,
  });

  final String txnId;

  @override
  OpKind get kind => OpKind.txnDeleted;

  @override
  Map<String, Object?> fields() => {'txnId': txnId};

  factory TxnDeleted.fromJson(Map<String, Object?> json) => TxnDeleted(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    txnId: json['txnId']! as String,
  );
}

/// 撤销一次删除：之前那条 [TxnDeleted] 不再生效。
final class TxnRestored extends Op {
  const TxnRestored({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnId,
  });

  final String txnId;

  @override
  OpKind get kind => OpKind.txnRestored;

  @override
  Map<String, Object?> fields() => {'txnId': txnId};

  factory TxnRestored.fromJson(Map<String, Object?> json) => TxnRestored(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    txnId: json['txnId']! as String,
  );
}

/// 用户已经补全并确认一条截图识别流水。标记只影响待入账列表，
/// 不改变流水本身的收支、账户或统计状态。
final class TxnReviewCompleted extends Op {
  const TxnReviewCompleted({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnId,
  });

  final String txnId;

  @override
  OpKind get kind => OpKind.txnReviewCompleted;

  @override
  Map<String, Object?> fields() => {'txnId': txnId};

  factory TxnReviewCompleted.fromJson(Map<String, Object?> json) =>
      TxnReviewCompleted(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnId: json['txnId']! as String,
      );
}

final class AdjustmentAdded extends Op {
  const AdjustmentAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.accountId,
    required this.amountCents,
    required this.occurredAt,
    required this.note,
  });

  final String accountId;
  final int amountCents;
  final DateTime occurredAt;
  final String note;

  @override
  OpKind get kind => OpKind.adjustmentAdded;

  @override
  Map<String, Object?> fields() => {
    'accountId': accountId,
    'amountCents': amountCents,
    'occurredAt': occurredAt.toIso8601String(),
    'note': note,
  };

  factory AdjustmentAdded.fromJson(Map<String, Object?> json) =>
      AdjustmentAdded(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        accountId: json['accountId']! as String,
        amountCents: json['amountCents']! as int,
        occurredAt: _time(json, 'occurredAt'),
        note: json['note']! as String,
      );
}

final class Borrowed extends Op {
  const Borrowed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.fromAccountId,
    required this.toAccountId,
    required this.amountCents,
    this.dueAt,
    this.borrowedAt,
    required this.reason,
    this.advanceKind = AdvanceKind.internalTransfer,
    this.originTxnId,
    this.externalParty,
    this.claimStatus = AdvanceClaimStatus.none,
    this.settleToOrigin = true,
    this.budgetId,
  });

  /// 钱从哪个资金位置挪出来：这一侧记「待收回」。
  /// 待还（借入）时来源是对外的人，没有账户，这里为空。
  final String? fromAccountId;

  /// 钱临时挪到哪个资金位置：这一侧记「待归还」。挪去花了就没有这一侧。
  final String? toAccountId;
  final int amountCents;

  /// 约定补回 / 还款的日期。可以没有约定期限。
  final DateTime? dueAt;

  /// 借出 / 借入实际发生的日期；旧数据或未填时用记录时间。
  final DateTime? borrowedAt;
  final String reason;

  /// 外部报销 / 内部需补回 / 借出 / 借入。旧数据没有这个字段时按内部垫付处理。
  final AdvanceKind advanceKind;

  /// 被标记为垫付的那笔支出。外部报销用它挂回原始流水。
  final String? originTxnId;

  /// 外部对手方（公司、保险、个人）。`toAccountId == null` 时使用。
  final String? externalParty;

  /// 报销申请状态；内部垫付恒为 none。
  final AdvanceClaimStatus claimStatus;

  /// 无关联流水的收回 / 还款是否强制落回原账户。旧数据缺字段时按
  /// 强制补回处理；置为 false 时不补资金腿，钱到哪由真实流水关联决定。
  final bool settleToOrigin;

  /// 这笔垫付 / 待收占用的分配预算节点；空表示不占用任何预算。
  final String? budgetId;

  @override
  OpKind get kind => OpKind.borrowed;

  @override
  Map<String, Object?> fields() => {
    'fromAccountId': fromAccountId,
    'toAccountId': toAccountId,
    'amountCents': amountCents,
    'dueAt': dueAt?.toIso8601String(),
    'borrowedAt': borrowedAt?.toIso8601String(),
    'reason': reason,
    'advanceKind': advanceKind.name,
    'originTxnId': originTxnId,
    'externalParty': externalParty,
    'claimStatus': claimStatus.name,
    'settleToOrigin': settleToOrigin,
    if (budgetId != null) 'budgetId': budgetId,
  };

  factory Borrowed.fromJson(Map<String, Object?> json) => Borrowed(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    fromAccountId: json['fromAccountId'] as String?,
    toAccountId: json['toAccountId'] as String?,
    amountCents: json['amountCents']! as int,
    dueAt: json['dueAt'] == null ? null : _time(json, 'dueAt'),
    borrowedAt: json['borrowedAt'] == null ? null : _time(json, 'borrowedAt'),
    reason: json['reason']! as String,
    advanceKind:
        AdvanceKind.values.asNameMap()[json['advanceKind']] ??
        AdvanceKind.internalTransfer,
    originTxnId: json['originTxnId'] as String?,
    externalParty: json['externalParty'] as String?,
    claimStatus:
        AdvanceClaimStatus.values.asNameMap()[json['claimStatus']] ??
        AdvanceClaimStatus.none,
    settleToOrigin: json['settleToOrigin'] as bool? ?? true,
    budgetId: json['budgetId'] as String?,
  );
}

final class BorrowRepaid extends Op {
  const BorrowRepaid({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.borrowId,
    required this.amountCents,
    this.txnId,
    this.settledAt,
  });

  /// 指向 `Borrowed` 的 op id。允许分次补回。
  final String borrowId;
  final int amountCents;

  /// 关联的真实到账流水。为空时派生层补一条虚拟结算流水。
  final String? txnId;

  /// 到账时间；旧数据用 op 记录时间。
  final DateTime? settledAt;

  @override
  OpKind get kind => OpKind.borrowRepaid;

  @override
  Map<String, Object?> fields() => {
    'borrowId': borrowId,
    'amountCents': amountCents,
    'txnId': txnId,
    'settledAt': settledAt?.toIso8601String(),
  };

  factory BorrowRepaid.fromJson(Map<String, Object?> json) => BorrowRepaid(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    borrowId: json['borrowId']! as String,
    amountCents: json['amountCents']! as int,
    txnId: json['txnId'] as String?,
    settledAt: json['settledAt'] == null ? null : _time(json, 'settledAt'),
  );
}

final class ImportBatchRecorded extends Op {
  const ImportBatchRecorded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.batchId,
    required this.source,
    required this.rangeStart,
    required this.rangeEnd,
    required this.rows,
    required this.newTxns,
    required this.merged,
    required this.issues,
    required this.rejectedReason,
    this.rawId = '',
    this.pendingRows = const [],
  });

  final String batchId;
  final CaptureKind source;
  final DateTime rangeStart;
  final DateTime rangeEnd;
  final int rows;
  final int newTxns;
  final int merged;
  final int issues;
  final String? rejectedReason;

  /// 这次导入写入的原文 id；行流水 id 由它与 rowIndex 组合而成。
  final String rawId;

  /// 无法明确合并、也无法明确新增的草稿行号，留给待对账处理。
  final List<int> pendingRows;

  @override
  OpKind get kind => OpKind.importBatchRecorded;

  @override
  Map<String, Object?> fields() => {
    'batchId': batchId,
    'source': source.name,
    'rangeStart': rangeStart.toIso8601String(),
    'rangeEnd': rangeEnd.toIso8601String(),
    'rows': rows,
    'newTxns': newTxns,
    'merged': merged,
    'issues': issues,
    'rejectedReason': rejectedReason,
    if (rawId.isNotEmpty) 'rawId': rawId,
    if (pendingRows.isNotEmpty) 'pendingRows': pendingRows,
  };

  factory ImportBatchRecorded.fromJson(Map<String, Object?> json) =>
      ImportBatchRecorded(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        batchId: json['batchId']! as String,
        source: CaptureKind.values.byName(json['source']! as String),
        rangeStart: _time(json, 'rangeStart'),
        rangeEnd: _time(json, 'rangeEnd'),
        rows: json['rows']! as int,
        newTxns: json['newTxns']! as int,
        merged: json['merged']! as int,
        issues: json['issues']! as int,
        rejectedReason: json['rejectedReason'] as String?,
        rawId: json['rawId'] as String? ?? '',
        pendingRows: (json['pendingRows'] as List<Object?>? ?? const [])
            .cast<int>(),
      );
}

/// 手动补记的一笔流水。账户只带账单里的写法，派生层负责归一与建号。
final class TxnAdded extends Op {
  const TxnAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.accountHint,
    required this.occurredAt,
    required this.amountCents,
    required this.direction,
    required this.flow,
    required this.counterparty,
    required this.description,
    this.categoryId,
    this.affectsBalance = true,
  });

  final String? accountHint;
  final DateTime occurredAt;

  /// 恒为正数；方向由 [direction] 给出。
  final int amountCents;
  final Direction direction;

  /// 只允许 expense / income / excluded。
  final FlowKind flow;
  final String counterparty;
  final String description;

  /// 手动记账时选的类目；为空表示未分类，后续仍可被自动归类。
  final String? categoryId;

  /// 是否影响账户余额。手动「不计入」只留记录，不动余额。
  /// 旧数据没有这个字段时按影响余额处理。
  final bool affectsBalance;

  @override
  OpKind get kind => OpKind.txnAdded;

  @override
  Map<String, Object?> fields() => {
    'accountHint': accountHint,
    'occurredAt': occurredAt.toIso8601String(),
    'amountCents': amountCents,
    'direction': direction.name,
    'flow': flow.name,
    'counterparty': counterparty,
    'description': description,
    if (categoryId != null) 'categoryId': categoryId,
    if (!affectsBalance) 'affectsBalance': false,
  };

  factory TxnAdded.fromJson(Map<String, Object?> json) => TxnAdded(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    accountHint: json['accountHint'] as String?,
    occurredAt: _time(json, 'occurredAt'),
    amountCents: json['amountCents']! as int,
    direction: Direction.values.byName(json['direction']! as String),
    flow: FlowKind.values.byName(json['flow']! as String),
    counterparty: json['counterparty']! as String,
    description: json['description']! as String,
    categoryId: json['categoryId'] as String?,
    affectsBalance: json['affectsBalance'] as bool? ?? true,
  );
}

/// 手动补记的一笔自己账户之间的资金转移。两条腿与补回义务都由派生层生成，
/// 证据里只留用户实际选的两个账户、金额与是否要补回。
final class TransferAdded extends Op {
  const TransferAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.fromAccountHint,
    required this.toAccountHint,
    required this.amountCents,
    required this.occurredAt,
    this.needsRepay = false,
  });

  final String fromAccountHint;
  final String toAccountHint;

  /// 恒为正数；方向由转出 / 转入决定。
  final int amountCents;
  final DateTime occurredAt;

  /// 转出方要补回：转出账户记待补入，转入账户记待补出。
  final bool needsRepay;

  @override
  OpKind get kind => OpKind.transferAdded;

  @override
  Map<String, Object?> fields() => {
    'fromAccountHint': fromAccountHint,
    'toAccountHint': toAccountHint,
    'amountCents': amountCents,
    'occurredAt': occurredAt.toIso8601String(),
    'needsRepay': needsRepay,
  };

  factory TransferAdded.fromJson(Map<String, Object?> json) => TransferAdded(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    fromAccountHint: json['fromAccountHint']! as String,
    toAccountHint: json['toAccountHint']! as String,
    amountCents: json['amountCents']! as int,
    occurredAt: _time(json, 'occurredAt'),
    needsRepay: json['needsRepay'] as bool? ?? false,
  );
}

/// 用户把已有的某一笔流水标成资金转移。这笔流水本身就是转移的一侧，
/// 另一侧与是否要补回由用户指定；派生层在对侧没有真实流水时补一条
/// 同组镜像腿，并保留原流水的单号等信息。
final class TxnTransferMarked extends Op {
  const TxnTransferMarked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnId,
    this.fromAccountId,
    this.toAccountId,
    this.needsRepay = false,
  });

  final String txnId;

  /// 转出 / 转入账户。只标记状态、不设置补回时可以为空。
  final String? fromAccountId;
  final String? toAccountId;

  /// 转出方要补回：转出账户记待补入，转入账户记待补出。
  final bool needsRepay;

  @override
  OpKind get kind => OpKind.txnTransferMarked;

  @override
  Map<String, Object?> fields() => {
    'txnId': txnId,
    if (fromAccountId != null) 'fromAccountId': fromAccountId,
    if (toAccountId != null) 'toAccountId': toAccountId,
    'needsRepay': needsRepay,
  };

  factory TxnTransferMarked.fromJson(Map<String, Object?> json) =>
      TxnTransferMarked(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnId: json['txnId']! as String,
        fromAccountId: json['fromAccountId'] as String?,
        toAccountId: json['toAccountId'] as String?,
        needsRepay: json['needsRepay'] as bool? ?? false,
      );
}

/// 用户确认一组流水是同一笔。合并结果仍由派生层按字段显式程度算。
final class TxnMergeConfirmed extends Op {
  const TxnMergeConfirmed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnIds,
    this.keepTxnId,
    this.overrideTime,
  });

  final List<String> txnIds;

  /// 用户明确选择保留哪一笔。旧记录没有这个字段时按最早一条保留。
  final String? keepTxnId;

  /// 合并后用这条时间替换保留项的时间；导入匹配校准时间时写入。
  final DateTime? overrideTime;

  @override
  OpKind get kind => OpKind.txnMergeConfirmed;

  @override
  Map<String, Object?> fields() => {
    'txnIds': txnIds,
    if (keepTxnId != null) 'keepTxnId': keepTxnId,
    if (overrideTime != null) 'overrideTime': overrideTime!.toIso8601String(),
  };

  factory TxnMergeConfirmed.fromJson(Map<String, Object?> json) =>
      TxnMergeConfirmed(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnIds: _strings(json['txnIds']),
        keepTxnId: json['keepTxnId'] as String?,
        overrideTime: switch (json['overrideTime']) {
          final String raw => DateTime.tryParse(raw),
          _ => null,
        },
      );
}

/// 用户判定一组流水不是同一笔：各自保留，也不再提示疑似同一笔。
final class TxnMergeRejected extends Op {
  const TxnMergeRejected({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnIds,
  });

  final List<String> txnIds;

  @override
  OpKind get kind => OpKind.txnMergeRejected;

  @override
  Map<String, Object?> fields() => {'txnIds': txnIds};

  factory TxnMergeRejected.fromJson(Map<String, Object?> json) =>
      TxnMergeRejected(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnIds: _strings(json['txnIds']),
      );
}

/// 撤销一次合并：之前对同一组流水的 [TxnMergeConfirmed] 不再生效。
final class TxnMergeSplit extends Op {
  const TxnMergeSplit({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnIds,
  });

  final List<String> txnIds;

  @override
  OpKind get kind => OpKind.txnMergeSplit;

  @override
  Map<String, Object?> fields() => {'txnIds': txnIds};

  factory TxnMergeSplit.fromJson(Map<String, Object?> json) => TxnMergeSplit(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    txnIds: _strings(json['txnIds']),
  );
}

/// 用户确认几条流水属于同一次支付（订单 / 支付单 / 资金腿）。
final class PathLinked extends Op {
  const PathLinked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    this.orderTxnId,
    this.paymentTxnId,
    this.legTxnId,
  });

  final String? orderTxnId;
  final String? paymentTxnId;
  final String? legTxnId;

  @override
  OpKind get kind => OpKind.pathLinked;

  @override
  Map<String, Object?> fields() => {
    if (orderTxnId != null) 'orderTxnId': orderTxnId,
    if (paymentTxnId != null) 'paymentTxnId': paymentTxnId,
    if (legTxnId != null) 'legTxnId': legTxnId,
  };

  factory PathLinked.fromJson(Map<String, Object?> json) => PathLinked(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    orderTxnId: json['orderTxnId'] as String?,
    paymentTxnId: json['paymentTxnId'] as String?,
    legTxnId: json['legTxnId'] as String?,
  );
}

/// 微信转账页面/通知观察到的生命周期证据。转账身份由来源 raw 与转账时间
/// 决定；这里只存身份字段与状态，匹配在派生层实时计算。
final class WechatTransferEvent extends Op {
  const WechatTransferEvent({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.eventKind,
    required this.direction,
    required this.counterparty,
    required this.occurredAt,
    required this.sourceRawId,
    required this.parserVersion,
    this.amountCents,
    this.accountHint,
    this.accountInferred = false,
    this.timeInferred = false,
    this.receivedAt,
  });

  /// 与 `Op.kind` 同名会冲突，Dart 字段用 eventKind；JSON 键也是 eventKind。
  final WechatTransferEventKind eventKind;
  final WechatTransferDirection direction;

  /// 详情页可能只有状态没有金额。
  final int? amountCents;
  final String counterparty;

  /// 转账时间；意图页用观察时刻。
  final DateTime occurredAt;
  final String? accountHint;

  /// 账户来自裸「零钱」行，不是「付款方式」标签。
  final bool accountInferred;

  /// 支付成功页没有转账时间，先用观察时刻占位；详情页到达后校正。
  final bool timeInferred;

  /// 对方收款页写明的实际收款时间。
  final DateTime? receivedAt;

  /// 首次观察到这笔转账的原始记录 id，同时也是 transferId。
  final String sourceRawId;
  final int parserVersion;

  @override
  OpKind get kind => OpKind.wechatTransferEvent;

  @override
  Map<String, Object?> fields() => {
    'eventKind': eventKind.name,
    'direction': direction.name,
    if (amountCents != null) 'amountCents': amountCents,
    'counterparty': counterparty,
    'occurredAt': occurredAt.toIso8601String(),
    if (accountHint != null) 'accountHint': accountHint,
    'accountInferred': accountInferred,
    if (timeInferred) 'timeInferred': true,
    if (receivedAt != null) 'receivedAt': receivedAt!.toIso8601String(),
    'sourceRawId': sourceRawId,
    'parserVersion': parserVersion,
  };

  factory WechatTransferEvent.fromJson(Map<String, Object?> json) =>
      WechatTransferEvent(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        eventKind: WechatTransferEventKind.values.byName(
          json['eventKind']! as String,
        ),
        direction: WechatTransferDirection.values.byName(
          json['direction']! as String,
        ),
        amountCents: json['amountCents'] as int?,
        counterparty: json['counterparty']! as String,
        occurredAt: _time(json, 'occurredAt'),
        accountHint: json['accountHint'] as String?,
        accountInferred: json['accountInferred'] as bool? ?? false,
        timeInferred: json['timeInferred'] as bool? ?? false,
        receivedAt: json['receivedAt'] == null
            ? null
            : _time(json, 'receivedAt'),
        sourceRawId: json['sourceRawId']! as String,
        parserVersion: json['parserVersion']! as int,
      );
}

/// 用户把一条没有身份的状态事件指到某笔待确认转账。
final class WechatTransferMatched extends Op {
  const WechatTransferMatched({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.sourceRawId,
    required this.transferId,
  });

  final String sourceRawId;
  final String transferId;

  @override
  OpKind get kind => OpKind.wechatTransferMatched;

  @override
  Map<String, Object?> fields() => {
    'sourceRawId': sourceRawId,
    'transferId': transferId,
  };

  factory WechatTransferMatched.fromJson(Map<String, Object?> json) =>
      WechatTransferMatched(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        sourceRawId: json['sourceRawId']! as String,
        transferId: json['transferId']! as String,
      );
}

/// 用户给某笔转账指定出账账户（含未确认账户的补选）。
final class WechatTransferAccountAssigned extends Op {
  const WechatTransferAccountAssigned({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.transferId,
    required this.accountHint,
  });

  final String transferId;
  final String accountHint;

  @override
  OpKind get kind => OpKind.wechatTransferAccountAssigned;

  @override
  Map<String, Object?> fields() => {
    'transferId': transferId,
    'accountHint': accountHint,
  };

  factory WechatTransferAccountAssigned.fromJson(Map<String, Object?> json) =>
      WechatTransferAccountAssigned(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        transferId: json['transferId']! as String,
        accountHint: json['accountHint']! as String,
      );
}

/// 用户放弃一条无法匹配的状态事件。
final class WechatTransferIgnored extends Op {
  const WechatTransferIgnored({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.sourceRawId,
  });

  final String sourceRawId;

  @override
  OpKind get kind => OpKind.wechatTransferIgnored;

  @override
  Map<String, Object?> fields() => {'sourceRawId': sourceRawId};

  factory WechatTransferIgnored.fromJson(Map<String, Object?> json) =>
      WechatTransferIgnored(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        sourceRawId: json['sourceRawId']! as String,
      );
}

/// 用户把一组终态通知补记成了一笔普通流水。
final class WechatTransferHandled extends Op {
  const WechatTransferHandled({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.sourceRawIds,
    required this.txnId,
  });

  final List<String> sourceRawIds;
  final String txnId;

  @override
  OpKind get kind => OpKind.wechatTransferHandled;

  @override
  Map<String, Object?> fields() => {
    'sourceRawIds': sourceRawIds,
    'txnId': txnId,
  };

  factory WechatTransferHandled.fromJson(Map<String, Object?> json) =>
      WechatTransferHandled(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        sourceRawIds: (json['sourceRawIds']! as List<Object?>).cast<String>(),
        txnId: json['txnId']! as String,
      );
}

/// 用户判定这几条流水不是同一次支付：不再自动把它们配成路径。
final class PathRejected extends Op {
  const PathRejected({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnIds,
  });

  final List<String> txnIds;

  @override
  OpKind get kind => OpKind.pathRejected;

  @override
  Map<String, Object?> fields() => {'txnIds': txnIds};

  factory PathRejected.fromJson(Map<String, Object?> json) => PathRejected(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    txnIds: _strings(json['txnIds']),
  );
}

/// 用户新增一个类目。`categoryId` 用 op id，跨设备重放时保持不变。
final class CategoryAdded extends Op {
  const CategoryAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.categoryId,
    required this.name,
    required this.parentId,
    required this.categoryKind,
    this.iconKey,
  });

  final String categoryId;
  final String name;
  final String? parentId;
  final CategoryKind categoryKind;

  /// 创建时选的自定义图标；为空按类目名取默认图标。
  final String? iconKey;

  @override
  OpKind get kind => OpKind.categoryAdded;

  @override
  Map<String, Object?> fields() => {
    'categoryId': categoryId,
    'name': name,
    'parentId': parentId,
    'categoryKind': categoryKind.name,
    if (iconKey != null) 'iconKey': iconKey,
  };

  factory CategoryAdded.fromJson(Map<String, Object?> json) => CategoryAdded(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    categoryId: json['categoryId']! as String,
    name: json['name']! as String,
    parentId: json['parentId'] as String?,
    categoryKind: CategoryKind.values.byName(json['categoryKind']! as String),
    iconKey: json['iconKey'] as String?,
  );
}

final class CategoryRenamed extends Op {
  const CategoryRenamed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.categoryId,
    required this.name,
  });

  final String categoryId;
  final String name;

  @override
  OpKind get kind => OpKind.categoryRenamed;

  @override
  Map<String, Object?> fields() => {'categoryId': categoryId, 'name': name};

  factory CategoryRenamed.fromJson(Map<String, Object?> json) =>
      CategoryRenamed(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        categoryId: json['categoryId']! as String,
        name: json['name']! as String,
      );
}

final class CategoryArchived extends Op {
  const CategoryArchived({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.categoryId,
    required this.archived,
  });

  final String categoryId;
  final bool archived;

  @override
  OpKind get kind => OpKind.categoryArchived;

  @override
  Map<String, Object?> fields() => {
    'categoryId': categoryId,
    'archived': archived,
  };

  factory CategoryArchived.fromJson(Map<String, Object?> json) =>
      CategoryArchived(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        categoryId: json['categoryId']! as String,
        archived: json['archived'] as bool? ?? true,
      );
}

/// 用户给类目换图标；`iconKey` 为空表示恢复按名称取默认图标。
final class CategoryIconChanged extends Op {
  const CategoryIconChanged({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.categoryId,
    required this.iconKey,
  });

  final String categoryId;
  final String? iconKey;

  @override
  OpKind get kind => OpKind.categoryIconChanged;

  @override
  Map<String, Object?> fields() => {
    'categoryId': categoryId,
    'iconKey': iconKey,
  };

  factory CategoryIconChanged.fromJson(Map<String, Object?> json) =>
      CategoryIconChanged(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        categoryId: json['categoryId']! as String,
        iconKey: json['iconKey'] as String?,
      );
}
/// 用户把垫付标记为「待报销」。内部垫付不使用。
final class BorrowClaimed extends Op {
  const BorrowClaimed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.borrowId,
  });

  final String borrowId;

  @override
  OpKind get kind => OpKind.borrowClaimed;

  @override
  Map<String, Object?> fields() => {'borrowId': borrowId};

  factory BorrowClaimed.fromJson(Map<String, Object?> json) => BorrowClaimed(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    borrowId: json['borrowId']! as String,
  );
}

/// 用户更新一笔应收的预计损失。名义金额和已收回金额不变。
final class BorrowLossEstimated extends Op {
  const BorrowLossEstimated({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.borrowId,
    required this.estimatedLossCents,
  });

  final String borrowId;
  final int estimatedLossCents;

  @override
  OpKind get kind => OpKind.borrowLossEstimated;

  @override
  Map<String, Object?> fields() => {
    'borrowId': borrowId,
    'estimatedLossCents': estimatedLossCents,
  };

  factory BorrowLossEstimated.fromJson(Map<String, Object?> json) =>
      BorrowLossEstimated(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        borrowId: json['borrowId']! as String,
        estimatedLossCents: json['estimatedLossCents']! as int,
      );
}

/// 用户结束垫付，把未收回部分转为个人支出。
final class BorrowWrittenOff extends Op {
  const BorrowWrittenOff({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.borrowId,
    required this.amountCents,
    this.categoryId,
    this.occurredAt,
  });

  final String borrowId;
  final int amountCents;
  final String? categoryId;

  /// 结束操作的发生时间；个人支出仍按原支出月份统计。
  final DateTime? occurredAt;

  @override
  OpKind get kind => OpKind.borrowWrittenOff;

  @override
  Map<String, Object?> fields() => {
    'borrowId': borrowId,
    'amountCents': amountCents,
    'categoryId': categoryId,
    'occurredAt': occurredAt?.toIso8601String(),
  };

  factory BorrowWrittenOff.fromJson(Map<String, Object?> json) =>
      BorrowWrittenOff(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        borrowId: json['borrowId']! as String,
        amountCents: json['amountCents']! as int,
        categoryId: json['categoryId'] as String?,
        occurredAt: json['occurredAt'] == null
            ? null
            : _time(json, 'occurredAt'),
      );
}

/// 用户撤销内部垫付的补回要求。
final class BorrowCancelled extends Op {
  const BorrowCancelled({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.borrowId,
  });

  final String borrowId;

  @override
  OpKind get kind => OpKind.borrowCancelled;

  @override
  Map<String, Object?> fields() => {'borrowId': borrowId};

  factory BorrowCancelled.fromJson(Map<String, Object?> json) =>
      BorrowCancelled(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        borrowId: json['borrowId']! as String,
      );
}

/// 新增一个可复用的往来对象（公司、保险、个人）。
final class PartyAdded extends Op {
  const PartyAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.partyId,
    required this.name,
    this.partyKind = PartyKind.receivable,
    this.note = '',
  });

  final String partyId;
  final String name;

  /// 对象用在哪个方向。旧数据没有这个字段，一律按待收读。
  final PartyKind partyKind;
  final String note;

  @override
  OpKind get kind => OpKind.partyAdded;

  @override
  Map<String, Object?> fields() => {
    'partyId': partyId,
    'name': name,
    'partyKind': partyKind.name,
    'note': note,
  };

  factory PartyAdded.fromJson(Map<String, Object?> json) => PartyAdded(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    partyId: json['partyId']! as String,
    name: json['name']! as String,
    partyKind: _partyKindByName(json['partyKind']),
    note: json['note'] as String? ?? '',
  );
}

PartyKind _partyKindByName(Object? raw) => switch (raw) {
  'payable' => PartyKind.payable,
  _ => PartyKind.receivable,
};

final class PartyRenamed extends Op {
  const PartyRenamed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.partyId,
    required this.name,
    this.note,
  });

  final String partyId;
  final String name;

  /// 为空时保留原备注。
  final String? note;

  @override
  OpKind get kind => OpKind.partyRenamed;

  @override
  Map<String, Object?> fields() => {
    'partyId': partyId,
    'name': name,
    'note': note,
  };

  factory PartyRenamed.fromJson(Map<String, Object?> json) => PartyRenamed(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    partyId: json['partyId']! as String,
    name: json['name']! as String,
    note: json['note'] as String?,
  );
}

/// 停用只是从选择器隐藏，历史垫付仍按原名称展示。
final class PartyArchived extends Op {
  const PartyArchived({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.partyId,
    required this.archived,
  });

  final String partyId;
  final bool archived;

  @override
  OpKind get kind => OpKind.partyArchived;

  @override
  Map<String, Object?> fields() => {'partyId': partyId, 'archived': archived};

  factory PartyArchived.fromJson(Map<String, Object?> json) => PartyArchived(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    partyId: json['partyId']! as String,
    archived: json['archived'] as bool? ?? true,
  );
}

/// 配置一个智能还款计划。内置产品直接沿用稳定 id；信用卡等可创建自己的
/// 计划 id。账户属性保存在这里，但规划页只把结果呈现为智能还款计划。
final class SmartRepaymentPlanConfigured extends Op {
  const SmartRepaymentPlanConfigured({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.profileId,
    required this.accountId,
    required this.title,
    required this.providerId,
    required this.direction,
    required this.handlerId,
    this.statementDay,
    this.dueDay,
    this.archived = false,
  });

  final String profileId;
  final String accountId;
  final String title;
  final String providerId;
  final SmartRepaymentDirection direction;
  final String handlerId;
  final int? statementDay;
  final int? dueDay;
  final bool archived;

  @override
  OpKind get kind => OpKind.smartRepaymentPlanConfigured;

  @override
  Map<String, Object?> fields() => {
    'profileId': profileId,
    'accountId': accountId,
    'title': title,
    'providerId': providerId,
    'direction': direction.name,
    'handlerId': handlerId,
    'statementDay': statementDay,
    'dueDay': dueDay,
    'archived': archived,
  };

  factory SmartRepaymentPlanConfigured.fromJson(Map<String, Object?> json) =>
      SmartRepaymentPlanConfigured(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        profileId: json['profileId']! as String,
        accountId: json['accountId']! as String,
        title: json['title']! as String,
        providerId: json['providerId']! as String,
        direction: SmartRepaymentDirection.values.byName(
          json['direction']! as String,
        ),
        handlerId: json['handlerId']! as String,
        statementDay: json['statementDay'] as int?,
        dueDay: json['dueDay'] as int?,
        archived: json['archived'] as bool? ?? false,
      );
}

/// 一次已经发生的计划还款。它不必依赖某一条导入流水，也可以由账户之间的
/// 内部转移触发；金额只冲减指定账期的计划，不重新解释为消费支出。
/// 手动把一笔消费改到别的账期：覆盖按交易时间自动归期的结果。
///
/// [statementDate] 为空表示撤销手动改期，回到按交易时间自动归期。
final class SmartRepaymentChargeMoved extends Op {
  const SmartRepaymentChargeMoved({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.txnId,
    required this.profileId,
    required this.statementDate,
  });

  final String txnId;
  final String profileId;

  /// 目标账期的出账日；为空表示恢复自动归期。
  final DateTime? statementDate;

  @override
  OpKind get kind => OpKind.smartRepaymentChargeMoved;

  @override
  Map<String, Object?> fields() => {
    'txnId': txnId,
    'profileId': profileId,
    'statementDate': statementDate?.toIso8601String(),
  };

  factory SmartRepaymentChargeMoved.fromJson(Map<String, Object?> json) =>
      SmartRepaymentChargeMoved(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        txnId: json['txnId']! as String,
        profileId: json['profileId']! as String,
        statementDate: json['statementDate'] == null
            ? null
            : DateTime.parse(json['statementDate']! as String),
      );
}

final class SmartRepaymentRecorded extends Op {
  const SmartRepaymentRecorded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.profileId,
    required this.statementDate,
    required this.amountCents,
    required this.occurredOn,
    this.transferId,
  });

  final String profileId;

  /// `null` 表示没有配置出账日时形成的未定账期计划。
  final DateTime? statementDate;
  final int amountCents;
  final DateTime occurredOn;
  final String? transferId;

  @override
  OpKind get kind => OpKind.smartRepaymentRecorded;

  @override
  Map<String, Object?> fields() => {
    'profileId': profileId,
    'statementDate': statementDate?.toIso8601String(),
    'amountCents': amountCents,
    'occurredOn': occurredOn.toIso8601String(),
    'transferId': transferId,
  };

  factory SmartRepaymentRecorded.fromJson(Map<String, Object?> json) =>
      SmartRepaymentRecorded(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        profileId: json['profileId']! as String,
        statementDate: json['statementDate'] == null
            ? null
            : DateTime.parse(json['statementDate']! as String),
        amountCents: json['amountCents']! as int,
        occurredOn: _time(json, 'occurredOn'),
        transferId: json['transferId'] as String?,
      );
}

final class RecurringRuleCreated extends Op {
  const RecurringRuleCreated({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.ruleId,
    required this.version,
    this.planId,
  });

  final String ruleId;
  final RecurringRuleVersion version;

  /// 创建时归属的专项目标；之后以 `PlanMemberMoved` 为准。
  final String? planId;

  @override
  OpKind get kind => OpKind.recurringRuleCreated;

  @override
  Map<String, Object?> fields() => {
    'ruleId': ruleId,
    'version': version.toJson(),
    if (planId != null) 'planId': planId,
  };

  factory RecurringRuleCreated.fromJson(Map<String, Object?> json) =>
      RecurringRuleCreated(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        ruleId: json['ruleId']! as String,
        version: RecurringRuleVersion.fromJson(
          json['version']! as Map<String, Object?>,
        ),
        planId: json['planId'] as String?,
      );
}

final class RecurringRuleRevised extends Op {
  const RecurringRuleRevised({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.ruleId,
    required this.version,
  });

  final String ruleId;
  final RecurringRuleVersion version;

  @override
  OpKind get kind => OpKind.recurringRuleRevised;

  @override
  Map<String, Object?> fields() => {
    'ruleId': ruleId,
    'version': version.toJson(),
  };

  factory RecurringRuleRevised.fromJson(Map<String, Object?> json) =>
      RecurringRuleRevised(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        ruleId: json['ruleId']! as String,
        version: RecurringRuleVersion.fromJson(
          json['version']! as Map<String, Object?>,
        ),
      );
}

final class RecurringRuleStopped extends Op {
  const RecurringRuleStopped({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.ruleId,
    required this.effectiveFrom,
  });

  final String ruleId;
  final DateTime effectiveFrom;

  @override
  OpKind get kind => OpKind.recurringRuleStopped;

  @override
  Map<String, Object?> fields() => {
    'ruleId': ruleId,
    'effectiveFrom': effectiveFrom.toIso8601String(),
  };

  factory RecurringRuleStopped.fromJson(Map<String, Object?> json) =>
      RecurringRuleStopped(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        ruleId: json['ruleId']! as String,
        effectiveFrom: _time(json, 'effectiveFrom'),
      );
}

final class FutureFlowAdded extends Op {
  const FutureFlowAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.spec,
    this.planId,
  });

  final PlannedFlowSpec spec;

  /// 创建时归属的专项目标；之后以 `PlanMemberMoved` 为准。
  final String? planId;

  @override
  OpKind get kind => OpKind.futureFlowAdded;

  @override
  Map<String, Object?> fields() => {
    'spec': spec.toJson(),
    if (planId != null) 'planId': planId,
  };

  factory FutureFlowAdded.fromJson(Map<String, Object?> json) =>
      FutureFlowAdded(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        spec: PlannedFlowSpec.fromJson(json['spec']! as Map<String, Object?>),
        planId: json['planId'] as String?,
      );
}

final class FutureFlowSkipped extends Op {
  const FutureFlowSkipped({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.futureFlowId,
  });

  final String futureFlowId;

  @override
  OpKind get kind => OpKind.futureFlowSkipped;

  @override
  Map<String, Object?> fields() => {'futureFlowId': futureFlowId};

  factory FutureFlowSkipped.fromJson(Map<String, Object?> json) =>
      FutureFlowSkipped(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        futureFlowId: json['futureFlowId']! as String,
      );
}

/// 撤销此前对一条计划期次的跳过；之后的日期状态重新生效。
/// 已删除的期次仍由 [FutureFlowDeleted] 的墓碑过滤，不会被补回。
final class FutureFlowSkipUndone extends Op {
  const FutureFlowSkipUndone({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.futureFlowId,
  });

  final String futureFlowId;

  @override
  OpKind get kind => OpKind.futureFlowSkipUndone;

  @override
  Map<String, Object?> fields() => {'futureFlowId': futureFlowId};

  factory FutureFlowSkipUndone.fromJson(Map<String, Object?> json) =>
      FutureFlowSkipUndone(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        futureFlowId: json['futureFlowId']! as String,
      );
}

final class FutureFlowCancelled extends Op {
  const FutureFlowCancelled({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.futureFlowId,
  });

  final String futureFlowId;

  @override
  OpKind get kind => OpKind.futureFlowCancelled;

  @override
  Map<String, Object?> fields() => {'futureFlowId': futureFlowId};

  factory FutureFlowCancelled.fromJson(Map<String, Object?> json) =>
      FutureFlowCancelled(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        futureFlowId: json['futureFlowId']! as String,
      );
}

/// 从规划视图永久移除一条计划期次；真实流水与结算证据不受影响。
/// 周期规则的期次用期次 id 建墓碑，因此规则继续运行时也不会重新出现。
final class FutureFlowDeleted extends Op {
  const FutureFlowDeleted({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.futureFlowId,
  });

  final String futureFlowId;

  @override
  OpKind get kind => OpKind.futureFlowDeleted;

  @override
  Map<String, Object?> fields() => {'futureFlowId': futureFlowId};

  factory FutureFlowDeleted.fromJson(Map<String, Object?> json) =>
      FutureFlowDeleted(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        futureFlowId: json['futureFlowId']! as String,
      );
}

final class FutureFlowSettlementLinked extends Op {
  const FutureFlowSettlementLinked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.futureFlowId,
    required this.txnId,
    required this.amountCents,
  });

  final String futureFlowId;
  final String txnId;
  final int amountCents;

  @override
  OpKind get kind => OpKind.futureFlowSettlementLinked;

  @override
  Map<String, Object?> fields() => {
    'futureFlowId': futureFlowId,
    'txnId': txnId,
    'amountCents': amountCents,
  };

  factory FutureFlowSettlementLinked.fromJson(Map<String, Object?> json) =>
      FutureFlowSettlementLinked(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        futureFlowId: json['futureFlowId']! as String,
        txnId: json['txnId']! as String,
        amountCents: json['amountCents']! as int,
      );
}

final class FutureFlowSettlementUnlinked extends Op {
  const FutureFlowSettlementUnlinked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.futureFlowId,
    required this.txnId,
  });

  final String futureFlowId;
  final String txnId;

  @override
  OpKind get kind => OpKind.futureFlowSettlementUnlinked;

  @override
  Map<String, Object?> fields() => {
    'futureFlowId': futureFlowId,
    'txnId': txnId,
  };

  factory FutureFlowSettlementUnlinked.fromJson(Map<String, Object?> json) =>
      FutureFlowSettlementUnlinked(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        futureFlowId: json['futureFlowId']! as String,
        txnId: json['txnId']! as String,
      );
}

final class BudgetPlanCreated extends Op {
  const BudgetPlanCreated({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.planId,
    required this.period,
    required this.anchorDate,
    required this.version,
    this.periodInterval = 1,
  });

  final String planId;
  final BudgetPeriodUnit period;
  final DateTime anchorDate;

  /// 每 [periodInterval] 个周期单位一个周期；旧数据缺省为 1。
  final int periodInterval;
  final BudgetPlanVersion version;

  @override
  OpKind get kind => OpKind.budgetPlanCreated;

  @override
  Map<String, Object?> fields() => {
    'planId': planId,
    'period': period.name,
    if (periodInterval != 1) 'periodInterval': periodInterval,
    'anchorDate': anchorDate.toIso8601String(),
    'version': version.toJson(),
  };

  factory BudgetPlanCreated.fromJson(Map<String, Object?> json) =>
      BudgetPlanCreated(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        planId: json['planId']! as String,
        period: BudgetPeriodUnit.values.byName(json['period']! as String),
        periodInterval: json['periodInterval'] as int? ?? 1,
        anchorDate: _time(json, 'anchorDate'),
        version: BudgetPlanVersion.fromJson(
          json['version']! as Map<String, Object?>,
        ),
      );
}

final class BudgetPlanRevised extends Op {
  const BudgetPlanRevised({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.planId,
    required this.version,
  });

  final String planId;
  final BudgetPlanVersion version;

  @override
  OpKind get kind => OpKind.budgetPlanRevised;

  @override
  Map<String, Object?> fields() => {
    'planId': planId,
    'version': version.toJson(),
  };

  factory BudgetPlanRevised.fromJson(Map<String, Object?> json) =>
      BudgetPlanRevised(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        planId: json['planId']! as String,
        version: BudgetPlanVersion.fromJson(
          json['version']! as Map<String, Object?>,
        ),
      );
}

final class BudgetPlanClosed extends Op {
  const BudgetPlanClosed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.planId,
    required this.effectiveFrom,
  });

  final String planId;
  final DateTime effectiveFrom;

  @override
  OpKind get kind => OpKind.budgetPlanClosed;

  @override
  Map<String, Object?> fields() => {
    'planId': planId,
    'effectiveFrom': effectiveFrom.toIso8601String(),
  };

  factory BudgetPlanClosed.fromJson(Map<String, Object?> json) =>
      BudgetPlanClosed(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        planId: json['planId']! as String,
        effectiveFrom: _time(json, 'effectiveFrom'),
      );
}

/// 预算池之间的调拨记录。transfer 是正式转移（不需要补回），
/// borrow 是临时借调（源池挂一笔应收额度，直到结清或豁免）。
final class BudgetTransferAdded extends Op {
  const BudgetTransferAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.transferId,
    required this.fromBudgetId,
    required this.toBudgetId,
    required this.amountCents,
    required this.occurredAt,
    required this.semantics,
    this.note,
  });

  /// 预算调拨业务 id；与 op.id 分离，便于反向还款单指向同一 id。
  final String transferId;
  final String fromBudgetId;
  final String toBudgetId;

  /// 恒为正数；方向由 from / to 决定。
  final int amountCents;
  final DateTime occurredAt;
  final BudgetTransferSemantics semantics;
  final String? note;

  @override
  OpKind get kind => OpKind.budgetTransferAdded;

  @override
  Map<String, Object?> fields() => {
    'transferId': transferId,
    'fromBudgetId': fromBudgetId,
    'toBudgetId': toBudgetId,
    'amountCents': amountCents,
    'occurredAt': occurredAt.toIso8601String(),
    'semantics': semantics.name,
    if (note != null) 'note': note,
  };

  factory BudgetTransferAdded.fromJson(Map<String, Object?> json) =>
      BudgetTransferAdded(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        transferId: json['transferId']! as String,
        fromBudgetId: json['fromBudgetId']! as String,
        toBudgetId: json['toBudgetId']! as String,
        amountCents: json['amountCents']! as int,
        occurredAt: _time(json, 'occurredAt'),
        semantics:
            BudgetTransferSemantics.values.asNameMap()[json['semantics']] ??
            BudgetTransferSemantics.transfer,
        note: json['note'] as String?,
      );
}

/// 结清一笔借调：生成反向转移，指向原借调单。
final class BudgetTransferSettled extends Op {
  const BudgetTransferSettled({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.transferId,
    required this.viaTransferId,
  });

  final String transferId;

  /// 结清所用的反向调拨单 id（本身也是一条 BudgetTransferAdded）。
  final String viaTransferId;

  @override
  OpKind get kind => OpKind.budgetTransferSettled;

  @override
  Map<String, Object?> fields() => {
    'transferId': transferId,
    'viaTransferId': viaTransferId,
  };

  factory BudgetTransferSettled.fromJson(Map<String, Object?> json) =>
      BudgetTransferSettled(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        transferId: json['transferId']! as String,
        viaTransferId: json['viaTransferId']! as String,
      );
}

/// 豁免一笔借调：不需要补回，直接核销。
final class BudgetTransferForgiven extends Op {
  const BudgetTransferForgiven({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.transferId,
  });

  final String transferId;

  @override
  OpKind get kind => OpKind.budgetTransferForgiven;

  @override
  Map<String, Object?> fields() => {'transferId': transferId};

  factory BudgetTransferForgiven.fromJson(Map<String, Object?> json) =>
      BudgetTransferForgiven(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        transferId: json['transferId']! as String,
      );
}

final class PlanCreated extends Op {
  const PlanCreated({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.planId,
    required this.spec,
  });

  /// 规划 id 与 op id 相同，和周期规则、预算的做法一致。
  final String planId;
  final PlanSpec spec;

  @override
  OpKind get kind => OpKind.planCreated;

  @override
  Map<String, Object?> fields() => {'planId': planId, 'spec': spec.toJson()};

  factory PlanCreated.fromJson(Map<String, Object?> json) => PlanCreated(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    planId: json['planId']! as String,
    spec: PlanSpec.fromJson(json['spec']! as Map<String, Object?>),
  );
}

final class PlanRevised extends Op {
  const PlanRevised({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.planId,
    required this.spec,
  });

  final String planId;

  /// 完整快照，最近一次生效。
  final PlanSpec spec;

  @override
  OpKind get kind => OpKind.planRevised;

  @override
  Map<String, Object?> fields() => {'planId': planId, 'spec': spec.toJson()};

  factory PlanRevised.fromJson(Map<String, Object?> json) => PlanRevised(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    planId: json['planId']! as String,
    spec: PlanSpec.fromJson(json['spec']! as Map<String, Object?>),
  );
}

final class PlanClosed extends Op {
  const PlanClosed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.planId,
  });

  final String planId;

  @override
  OpKind get kind => OpKind.planClosed;

  @override
  Map<String, Object?> fields() => {'planId': planId};

  factory PlanClosed.fromJson(Map<String, Object?> json) => PlanClosed(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    planId: json['planId']! as String,
  );
}

/// 暂停：计划保留但不再要求留存，也不从日常预算让出。
final class PlanPaused extends Op {
  const PlanPaused({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.planId,
  });

  final String planId;

  @override
  OpKind get kind => OpKind.planPaused;

  @override
  Map<String, Object?> fields() => {'planId': planId};

  factory PlanPaused.fromJson(Map<String, Object?> json) => PlanPaused(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    planId: json['planId']! as String,
  );
}

/// 启动：撤销暂停，恢复留存与预算让出的推导。
final class PlanResumed extends Op {
  const PlanResumed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.planId,
  });

  final String planId;

  @override
  OpKind get kind => OpKind.planResumed;

  @override
  Map<String, Object?> fields() => {'planId': planId};

  factory PlanResumed.fromJson(Map<String, Object?> json) => PlanResumed(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    planId: json['planId']! as String,
  );
}

/// 删除：这个计划不再出现在任何列表里。真实流水与已经结算的记录都留着。
final class PlanDeleted extends Op {
  const PlanDeleted({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.planId,
  });

  final String planId;

  @override
  OpKind get kind => OpKind.planDeleted;

  @override
  Map<String, Object?> fields() => {'planId': planId};

  factory PlanDeleted.fromJson(Map<String, Object?> json) => PlanDeleted(
    id: json['id']! as String,
    deviceId: json['deviceId']! as String,
    recordedAt: _time(json, 'recordedAt'),
    planId: json['planId']! as String,
  );
}

final class PlanMemberMoved extends Op {
  const PlanMemberMoved({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.memberKind,
    required this.memberId,
    this.planId,
  });

  final PlanMemberKind memberKind;

  /// 一次性收支的 id，或周期规则的 id（整条规则的期次一起移动）。
  final String memberId;

  /// 空 = 移出规划。最近一次移动生效，没有则取创建时的归属。
  final String? planId;

  @override
  OpKind get kind => OpKind.planMemberMoved;

  @override
  Map<String, Object?> fields() => {
    'memberKind': memberKind.name,
    'memberId': memberId,
    if (planId != null) 'planId': planId,
  };

  factory PlanMemberMoved.fromJson(Map<String, Object?> json) =>
      PlanMemberMoved(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        memberKind: PlanMemberKind.values.byName(json['memberKind']! as String),
        memberId: json['memberId']! as String,
        planId: json['planId'] as String?,
      );
}

final class PlanSavedAdjusted extends Op {
  const PlanSavedAdjusted({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.planId,
    required this.deltaCents,
    this.note,
    this.source = const PlanSavingSource.unspecified(),
    this.trigger = PlanSavingTrigger.manual,
    this.occurredOn,
    this.ledgerTxnId,
  });

  final String planId;

  /// 逻辑留存的增减：正数拨入，负数调回。不动任何账户余额。
  final int deltaCents;
  final String? note;

  /// 这笔钱从哪一块调出来的，只用于审计。旧记录没有来源。
  final PlanSavingSource source;

  /// 手记、自动划扣，还是目标创建时的期初留存。
  final PlanSavingTrigger trigger;

  /// 业务发生日；缺省按记录日读回。
  final DateTime? occurredOn;

  /// 伴随真实账户转账时挂对应流水；纯逻辑调拨为空。
  final String? ledgerTxnId;

  DateTime get effectiveOccurredOn => occurredOn ?? recordedAt;

  @override
  OpKind get kind => OpKind.planSavedAdjusted;

  @override
  Map<String, Object?> fields() => {
    'planId': planId,
    'deltaCents': deltaCents,
    if (note != null) 'note': note,
    if (source.kind != PlanSavingSourceKind.unspecified)
      'source': source.toJson(),
    if (trigger != PlanSavingTrigger.manual) 'trigger': trigger.name,
    if (occurredOn != null) 'occurredOn': occurredOn!.toIso8601String(),
    if (ledgerTxnId != null) 'ledgerTxnId': ledgerTxnId,
  };

  factory PlanSavedAdjusted.fromJson(Map<String, Object?> json) =>
      PlanSavedAdjusted(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        planId: json['planId']! as String,
        deltaCents: json['deltaCents']! as int,
        note: json['note'] as String?,
        source: PlanSavingSource.fromJson(
          json['source'] as Map<String, Object?>? ?? const {},
        ),
        trigger:
            PlanSavingTrigger.values.asNameMap()[json['trigger']] ??
            PlanSavingTrigger.manual,
        occurredOn: _optionalTime(json, 'occurredOn'),
        ledgerTxnId: json['ledgerTxnId'] as String?,
      );
}

/// 创建一个计划预算节点。子节点创建与父预算占用由同一条事实原子表达。
final class PlanBudgetNodeCreated extends Op {
  const PlanBudgetNodeCreated({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.node,
  });

  final PlanBudgetNode node;

  @override
  OpKind get kind => OpKind.planBudgetNodeCreated;

  @override
  Map<String, Object?> fields() => {'node': node.toJson()};

  factory PlanBudgetNodeCreated.fromJson(Map<String, Object?> json) =>
      PlanBudgetNodeCreated(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        node: PlanBudgetNode.fromJson(json['node']! as Map<String, Object?>),
      );
}

/// 用一个完整节点快照替换当前状态；创建事件和旧快照仍保留在历史中。
final class PlanBudgetNodeRevised extends Op {
  const PlanBudgetNodeRevised({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.node,
    this.effectiveOn,
  });

  final PlanBudgetNode node;
  final DateTime? effectiveOn;

  @override
  OpKind get kind => OpKind.planBudgetNodeRevised;

  @override
  Map<String, Object?> fields() => {
    'node': node.toJson(),
    if (effectiveOn != null) 'effectiveOn': effectiveOn!.toIso8601String(),
  };

  factory PlanBudgetNodeRevised.fromJson(Map<String, Object?> json) =>
      PlanBudgetNodeRevised(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        node: PlanBudgetNode.fromJson(json['node']! as Map<String, Object?>),
        effectiveOn: _optionalTime(json, 'effectiveOn'),
      );
}

final class PlanBudgetOwnShareChanged extends Op {
  const PlanBudgetOwnShareChanged({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.nodeId,
    required this.ownAmountCents,
    this.effectiveOn,
  });

  final String nodeId;
  final int ownAmountCents;
  final DateTime? effectiveOn;

  @override
  OpKind get kind => OpKind.planBudgetOwnShareChanged;

  @override
  Map<String, Object?> fields() => {
    'nodeId': nodeId,
    'ownAmountCents': ownAmountCents,
    if (effectiveOn != null) 'effectiveOn': effectiveOn!.toIso8601String(),
  };

  factory PlanBudgetOwnShareChanged.fromJson(Map<String, Object?> json) =>
      PlanBudgetOwnShareChanged(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        nodeId: json['nodeId']! as String,
        ownAmountCents: json['ownAmountCents']! as int,
        effectiveOn: _optionalTime(json, 'effectiveOn'),
      );
}

/// 一次决定同时替换一组直接子项，读取者不会看到额度守恒的中间状态。
final class PlanBudgetAllocationsRebalanced extends Op {
  const PlanBudgetAllocationsRebalanced({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.parentId,
    required this.children,
    this.effectiveOn,
  });

  final String parentId;
  final List<PlanBudgetNode> children;
  final DateTime? effectiveOn;

  @override
  OpKind get kind => OpKind.planBudgetAllocationsRebalanced;

  @override
  Map<String, Object?> fields() => {
    'parentId': parentId,
    'children': children.map((node) => node.toJson()).toList(),
    if (effectiveOn != null) 'effectiveOn': effectiveOn!.toIso8601String(),
  };

  factory PlanBudgetAllocationsRebalanced.fromJson(Map<String, Object?> json) =>
      PlanBudgetAllocationsRebalanced(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        parentId: json['parentId']! as String,
        children: (json['children']! as List<Object?>)
            .map(
              (node) => PlanBudgetNode.fromJson(node! as Map<String, Object?>),
            )
            .toList(growable: false),
        effectiveOn: _optionalTime(json, 'effectiveOn'),
      );
}

final class PlanBudgetNodeClosed extends Op {
  const PlanBudgetNodeClosed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.nodeId,
    required this.effectiveOn,
  });

  final String nodeId;
  final DateTime effectiveOn;

  @override
  OpKind get kind => OpKind.planBudgetNodeClosed;

  @override
  Map<String, Object?> fields() => {
    'nodeId': nodeId,
    'effectiveOn': effectiveOn.toIso8601String(),
  };

  factory PlanBudgetNodeClosed.fromJson(Map<String, Object?> json) =>
      PlanBudgetNodeClosed(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        nodeId: json['nodeId']! as String,
        effectiveOn: _time(json, 'effectiveOn'),
      );
}

final class PlanBudgetNodeReopened extends Op {
  const PlanBudgetNodeReopened({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.nodeId,
    required this.effectiveOn,
  });

  final String nodeId;
  final DateTime effectiveOn;

  @override
  OpKind get kind => OpKind.planBudgetNodeReopened;

  @override
  Map<String, Object?> fields() => {
    'nodeId': nodeId,
    'effectiveOn': effectiveOn.toIso8601String(),
  };

  factory PlanBudgetNodeReopened.fromJson(Map<String, Object?> json) =>
      PlanBudgetNodeReopened(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        nodeId: json['nodeId']! as String,
        effectiveOn: _time(json, 'effectiveOn'),
      );
}

final class PlanBudgetNodeMoved extends Op {
  const PlanBudgetNodeMoved({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.nodeId,
    required this.parentId,
    required this.effectiveOn,
  });

  final String nodeId;
  final String? parentId;
  final DateTime effectiveOn;

  @override
  OpKind get kind => OpKind.planBudgetNodeMoved;

  @override
  Map<String, Object?> fields() => {
    'nodeId': nodeId,
    if (parentId != null) 'parentId': parentId,
    'effectiveOn': effectiveOn.toIso8601String(),
  };

  factory PlanBudgetNodeMoved.fromJson(Map<String, Object?> json) =>
      PlanBudgetNodeMoved(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        nodeId: json['nodeId']! as String,
        parentId: json['parentId'] as String?,
        effectiveOn: _time(json, 'effectiveOn'),
      );
}

/// 永久移除一个计划节点及其整棵子树。
///
/// 与「封存」不同：封存保留节点和历史，只是不再形成计划；删除是把节点从
/// 计划树的所有读取里移除，已经发生的流水与结算记录不受影响。
final class PlanBudgetNodeDeleted extends Op {
  const PlanBudgetNodeDeleted({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.nodeId,
  });

  final String nodeId;

  @override
  OpKind get kind => OpKind.planBudgetNodeDeleted;

  @override
  Map<String, Object?> fields() => {'nodeId': nodeId};

  factory PlanBudgetNodeDeleted.fromJson(Map<String, Object?> json) =>
      PlanBudgetNodeDeleted(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        nodeId: json['nodeId']! as String,
      );
}

final class PlanSemanticsChanged extends Op {
  const PlanSemanticsChanged({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.semantics,
  });

  final PlanSemantics semantics;

  @override
  OpKind get kind => OpKind.planSemanticsChanged;

  @override
  Map<String, Object?> fields() => {'semantics': semantics.toJson()};

  factory PlanSemanticsChanged.fromJson(Map<String, Object?> json) =>
      PlanSemanticsChanged(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        semantics: PlanSemantics.fromJson(
          json['semantics']! as Map<String, Object?>,
        ),
      );
}

final class PlanRecurrenceRuleCreated extends Op {
  const PlanRecurrenceRuleCreated({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.rule,
  });

  final PlanRecurrenceRule rule;

  @override
  OpKind get kind => OpKind.planRecurrenceRuleCreated;

  @override
  Map<String, Object?> fields() => {'rule': rule.toJson()};

  factory PlanRecurrenceRuleCreated.fromJson(Map<String, Object?> json) =>
      PlanRecurrenceRuleCreated(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        rule: PlanRecurrenceRule.fromJson(
          json['rule']! as Map<String, Object?>,
        ),
      );
}

final class PlanRecurrenceRuleRevised extends Op {
  const PlanRecurrenceRuleRevised({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.rule,
  });

  final PlanRecurrenceRule rule;

  @override
  OpKind get kind => OpKind.planRecurrenceRuleRevised;

  @override
  Map<String, Object?> fields() => {'rule': rule.toJson()};

  factory PlanRecurrenceRuleRevised.fromJson(Map<String, Object?> json) =>
      PlanRecurrenceRuleRevised(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        rule: PlanRecurrenceRule.fromJson(
          json['rule']! as Map<String, Object?>,
        ),
      );
}

final class PlanRecurrenceRuleStopped extends Op {
  const PlanRecurrenceRuleStopped({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.ruleId,
    required this.effectiveOn,
  });

  final String ruleId;
  final DateTime effectiveOn;

  @override
  OpKind get kind => OpKind.planRecurrenceRuleStopped;

  @override
  Map<String, Object?> fields() => {
    'ruleId': ruleId,
    'effectiveOn': effectiveOn.toIso8601String(),
  };

  factory PlanRecurrenceRuleStopped.fromJson(Map<String, Object?> json) =>
      PlanRecurrenceRuleStopped(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        ruleId: json['ruleId']! as String,
        effectiveOn: _time(json, 'effectiveOn'),
      );
}

/// 永久移除一条周期规则：从规则列表里隐藏，已物化的期次与流水仍按历史保留。
final class PlanRecurrenceRuleDeleted extends Op {
  const PlanRecurrenceRuleDeleted({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.ruleId,
  });

  final String ruleId;

  @override
  OpKind get kind => OpKind.planRecurrenceRuleDeleted;

  @override
  Map<String, Object?> fields() => {'ruleId': ruleId};

  factory PlanRecurrenceRuleDeleted.fromJson(Map<String, Object?> json) =>
      PlanRecurrenceRuleDeleted(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        ruleId: json['ruleId']! as String,
      );
}

final class PlanRecurrenceMaterialized extends Op {
  const PlanRecurrenceMaterialized({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.ruleId,
    required this.occurrences,
  });

  final String ruleId;
  final List<PlanRecurrenceOccurrence> occurrences;

  @override
  OpKind get kind => OpKind.planRecurrenceMaterialized;

  @override
  Map<String, Object?> fields() => {
    'ruleId': ruleId,
    'occurrences': occurrences.map((value) => value.toJson()).toList(),
  };

  factory PlanRecurrenceMaterialized.fromJson(Map<String, Object?> json) =>
      PlanRecurrenceMaterialized(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        ruleId: json['ruleId']! as String,
        occurrences: (json['occurrences']! as List<Object?>)
            .map(
              (value) => PlanRecurrenceOccurrence.fromJson(
                value! as Map<String, Object?>,
              ),
            )
            .toList(growable: false),
      );
}

final class PlanFundingNeedCreated extends Op {
  const PlanFundingNeedCreated({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.need,
  });

  final PlanFundingNeed need;

  @override
  OpKind get kind => OpKind.planFundingNeedCreated;

  @override
  Map<String, Object?> fields() => {'need': need.toJson()};

  factory PlanFundingNeedCreated.fromJson(Map<String, Object?> json) =>
      PlanFundingNeedCreated(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        need: PlanFundingNeed.fromJson(json['need']! as Map<String, Object?>),
      );
}

final class AccountFundsReserved extends Op {
  const AccountFundsReserved({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.reservation,
  });

  final AccountFundReservation reservation;

  @override
  OpKind get kind => OpKind.accountFundsReserved;

  @override
  Map<String, Object?> fields() => {'reservation': reservation.toJson()};

  factory AccountFundsReserved.fromJson(Map<String, Object?> json) =>
      AccountFundsReserved(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        reservation: AccountFundReservation.fromJson(
          json['reservation']! as Map<String, Object?>,
        ),
      );
}

final class AccountFundsReleasedOp extends Op {
  const AccountFundsReleasedOp({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.release,
  });

  final AccountFundsReleased release;

  @override
  OpKind get kind => OpKind.accountFundsReleased;

  @override
  Map<String, Object?> fields() => {'release': release.toJson()};

  factory AccountFundsReleasedOp.fromJson(Map<String, Object?> json) =>
      AccountFundsReleasedOp(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        release: AccountFundsReleased.fromJson(
          json['release']! as Map<String, Object?>,
        ),
      );
}

final class IncomeCoverageAdded extends Op {
  const IncomeCoverageAdded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.coverage,
  });

  final IncomeFundingCoverage coverage;

  @override
  OpKind get kind => OpKind.incomeCoverageAdded;

  @override
  Map<String, Object?> fields() => {'coverage': coverage.toJson()};

  factory IncomeCoverageAdded.fromJson(Map<String, Object?> json) =>
      IncomeCoverageAdded(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        coverage: IncomeFundingCoverage.fromJson(
          json['coverage']! as Map<String, Object?>,
        ),
      );
}

final class IncomeCoverageWithdrawn extends Op {
  const IncomeCoverageWithdrawn({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.coverageId,
    required this.withdrawnOn,
  });

  final String coverageId;
  final DateTime withdrawnOn;

  @override
  OpKind get kind => OpKind.incomeCoverageWithdrawn;

  @override
  Map<String, Object?> fields() => {
    'coverageId': coverageId,
    'withdrawnOn': withdrawnOn.toIso8601String(),
  };

  factory IncomeCoverageWithdrawn.fromJson(Map<String, Object?> json) =>
      IncomeCoverageWithdrawn(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        coverageId: json['coverageId']! as String,
        withdrawnOn: _time(json, 'withdrawnOn'),
      );
}

final class PlanFundingSettlementConfirmed extends Op {
  const PlanFundingSettlementConfirmed({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.settlement,
  });

  final PlanSettlementConfirmed settlement;

  @override
  OpKind get kind => OpKind.planFundingSettlementConfirmed;

  @override
  Map<String, Object?> fields() => {'settlement': settlement.toJson()};

  factory PlanFundingSettlementConfirmed.fromJson(Map<String, Object?> json) =>
      PlanFundingSettlementConfirmed(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        settlement: PlanSettlementConfirmed.fromJson(
          json['settlement']! as Map<String, Object?>,
        ),
      );
}

/// 撤销一条动态计划归属，常用于更换或取消流水已选的计划。
///
/// 原始确认记录继续保留，作为只追加账本历史；读侧按撤销记录过滤。
final class PlanFundingSettlementRevoked extends Op {
  const PlanFundingSettlementRevoked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.settlementId,
  });

  final String settlementId;

  @override
  OpKind get kind => OpKind.planFundingSettlementRevoked;

  @override
  Map<String, Object?> fields() => {'settlementId': settlementId};

  factory PlanFundingSettlementRevoked.fromJson(Map<String, Object?> json) =>
      PlanFundingSettlementRevoked(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        settlementId: json['settlementId']! as String,
      );
}

final class InternalLoanOpened extends Op {
  const InternalLoanOpened({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.loan,
  });

  final InternalLoan loan;

  @override
  OpKind get kind => OpKind.internalLoanOpened;

  @override
  Map<String, Object?> fields() => {'loan': loan.toJson()};

  factory InternalLoanOpened.fromJson(Map<String, Object?> json) =>
      InternalLoanOpened(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        loan: InternalLoan.fromJson(json['loan']! as Map<String, Object?>),
      );
}

final class InternalLoanRepaid extends Op {
  const InternalLoanRepaid({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.loanId,
    required this.amountCents,
    required this.repaidOn,
  });

  final String loanId;
  final int amountCents;
  final DateTime repaidOn;

  @override
  OpKind get kind => OpKind.internalLoanRepaid;

  @override
  Map<String, Object?> fields() => {
    'loanId': loanId,
    'amountCents': amountCents,
    'repaidOn': repaidOn.toIso8601String(),
  };

  factory InternalLoanRepaid.fromJson(Map<String, Object?> json) =>
      InternalLoanRepaid(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        loanId: json['loanId']! as String,
        amountCents: json['amountCents']! as int,
        repaidOn: _time(json, 'repaidOn'),
      );
}

final class InternalLoanForgiven extends Op {
  const InternalLoanForgiven({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.loanId,
    required this.amountCents,
    required this.forgivenOn,
    required this.reason,
  });

  final String loanId;
  final int amountCents;
  final DateTime forgivenOn;
  final String reason;

  @override
  OpKind get kind => OpKind.internalLoanForgiven;

  @override
  Map<String, Object?> fields() => {
    'loanId': loanId,
    'amountCents': amountCents,
    'forgivenOn': forgivenOn.toIso8601String(),
    'reason': reason,
  };

  factory InternalLoanForgiven.fromJson(Map<String, Object?> json) =>
      InternalLoanForgiven(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        loanId: json['loanId']! as String,
        amountCents: json['amountCents']! as int,
        forgivenOn: _time(json, 'forgivenOn'),
        reason: json['reason']! as String,
      );
}

final class PlanMigrationLinkRecorded extends Op {
  const PlanMigrationLinkRecorded({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.link,
  });

  final PlanMigrationLink link;

  @override
  OpKind get kind => OpKind.planMigrationLinkRecorded;

  @override
  Map<String, Object?> fields() => {'link': link.toJson()};

  factory PlanMigrationLinkRecorded.fromJson(Map<String, Object?> json) =>
      PlanMigrationLinkRecorded(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        link: PlanMigrationLink.fromJson(json['link']! as Map<String, Object?>),
      );
}

final class FundingAllocationCreated extends Op {
  const FundingAllocationCreated({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.allocation,
  });

  final FundingAllocation allocation;

  @override
  OpKind get kind => OpKind.fundingAllocationCreated;

  @override
  Map<String, Object?> fields() => {'allocation': allocation.toJson()};

  factory FundingAllocationCreated.fromJson(Map<String, Object?> json) =>
      FundingAllocationCreated(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        allocation: FundingAllocation.fromJson(
          json['allocation']! as Map<String, Object?>,
        ),
      );
}

final class FundingAllocationRevoked extends Op {
  const FundingAllocationRevoked({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.allocationId,
    required this.effectiveFrom,
  });

  final String allocationId;
  final DateTime effectiveFrom;

  @override
  OpKind get kind => OpKind.fundingAllocationRevoked;

  @override
  Map<String, Object?> fields() => {
    'allocationId': allocationId,
    'effectiveFrom': effectiveFrom.toIso8601String(),
  };

  factory FundingAllocationRevoked.fromJson(Map<String, Object?> json) =>
      FundingAllocationRevoked(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        allocationId: json['allocationId']! as String,
        effectiveFrom: _time(json, 'effectiveFrom'),
      );
}

/// 用户级默认账户（总资金）的期初基线。
///
/// 没有账户时，总资金 = 基线 + 基线生效时刻之后的无账户流水。时间取
/// [occurredOn]，缺省用记录时刻，与账户期初余额的锚点语义一致。
final class TotalFundsBaselineSet extends Op {
  const TotalFundsBaselineSet({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.amountCents,
    this.occurredOn,
  });

  final int amountCents;
  final DateTime? occurredOn;

  @override
  OpKind get kind => OpKind.totalFundsBaselineSet;

  @override
  Map<String, Object?> fields() => {
    'amountCents': amountCents,
    if (occurredOn != null) 'occurredOn': occurredOn!.toIso8601String(),
  };

  factory TotalFundsBaselineSet.fromJson(Map<String, Object?> json) =>
      TotalFundsBaselineSet(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        amountCents: json['amountCents']! as int,
        occurredOn: json['occurredOn'] == null
            ? null
            : _time(json, 'occurredOn'),
      );
}

/// 支出预算创建时的收入负债比上限（百分比，0–100）。
///
/// 超前金额（未来预期收入覆盖不到的资金缺口）占预期收入的比例超过该上限时，
/// 保存支出预算需要二次确认或从其他预算调拨；只追加，取最后一条生效。
final class IncomeLeverageLimitSet extends Op {
  const IncomeLeverageLimitSet({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.percent,
  });

  final int percent;

  @override
  OpKind get kind => OpKind.incomeLeverageLimitSet;

  @override
  Map<String, Object?> fields() => {'percent': percent};

  factory IncomeLeverageLimitSet.fromJson(Map<String, Object?> json) =>
      IncomeLeverageLimitSet(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        percent: json['percent']! as int,
      );
}

/// 上一个结账周期超额消耗资金池的处理决定：安排补回（生成补回目标）或暂不补回。
final class PoolDeficitHandled extends Op {
  const PoolDeficitHandled({
    required super.id,
    required super.deviceId,
    required super.recordedAt,
    required this.periodMonth,
    required this.deficitCents,
    required this.mode,
    this.goalId,
    this.installments,
  });

  /// 结账周期，`YYYY-MM`。
  final String periodMonth;
  final int deficitCents;
  final PoolDeficitMode mode;
  final String? goalId;
  final int? installments;

  @override
  OpKind get kind => OpKind.poolDeficitHandled;

  @override
  Map<String, Object?> fields() => {
    'periodMonth': periodMonth,
    'deficitCents': deficitCents,
    'mode': mode.name,
    if (goalId != null) 'goalId': goalId,
    if (installments != null) 'installments': installments,
  };

  factory PoolDeficitHandled.fromJson(Map<String, Object?> json) =>
      PoolDeficitHandled(
        id: json['id']! as String,
        deviceId: json['deviceId']! as String,
        recordedAt: _time(json, 'recordedAt'),
        periodMonth: json['periodMonth']! as String,
        deficitCents: json['deficitCents']! as int,
        mode:
            PoolDeficitMode.values.asNameMap()[json['mode']] ??
            PoolDeficitMode.dismissed,
        goalId: json['goalId'] as String?,
        installments: json['installments'] as int?,
      );
}
