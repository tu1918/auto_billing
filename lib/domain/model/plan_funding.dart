import 'plan_budget.dart';
import 'planning.dart';

final class PlanFundingNeed {
  PlanFundingNeed({
    required this.id,
    required this.nodeId,
    required this.amountCents,
    required DateTime dueOn,
  }) : dueOn = planBudgetDay(dueOn);

  final String id;
  final String nodeId;
  final int amountCents;
  final DateTime dueOn;

  Map<String, Object?> toJson() => {
    'id': id,
    'nodeId': nodeId,
    'amountCents': amountCents,
    'dueOn': dueOn.toIso8601String(),
  };

  factory PlanFundingNeed.fromJson(Map<String, Object?> json) =>
      PlanFundingNeed(
        id: json['id']! as String,
        nodeId: json['nodeId']! as String,
        amountCents: json['amountCents']! as int,
        dueOn: DateTime.parse(json['dueOn']! as String),
      );
}

final class CreatePlanFundingNeed {
  const CreatePlanFundingNeed({
    required this.nodeId,
    required this.amountCents,
    required this.dueOn,
  });

  final String nodeId;
  final int amountCents;
  final DateTime dueOn;
}

/// 账户中已经留给某项支出的确定余额。它不改变账户事实，只减少可再使用的余额。
final class AccountFundReservation {
  AccountFundReservation({
    required this.id,
    required this.needId,
    required this.accountId,
    required this.amountCents,
    required DateTime reservedOn,
  }) : reservedOn = planBudgetDay(reservedOn);

  final String id;
  final String needId;
  final String accountId;
  final int amountCents;
  final DateTime reservedOn;

  Map<String, Object?> toJson() => {
    'id': id,
    'needId': needId,
    'accountId': accountId,
    'amountCents': amountCents,
    'reservedOn': reservedOn.toIso8601String(),
  };

  factory AccountFundReservation.fromJson(Map<String, Object?> json) =>
      AccountFundReservation(
        id: json['id']! as String,
        needId: json['needId']! as String,
        accountId: json['accountId']! as String,
        amountCents: json['amountCents']! as int,
        reservedOn: DateTime.parse(json['reservedOn']! as String),
      );
}

final class ReserveAccountFunds {
  const ReserveAccountFunds({
    required this.needId,
    required this.accountId,
    required this.amountCents,
    required this.reservedOn,
  });

  final String needId;
  final String accountId;
  final int amountCents;
  final DateTime reservedOn;
}

final class ReleaseAccountFunds {
  const ReleaseAccountFunds({
    required this.reservationId,
    required this.amountCents,
    required this.releasedOn,
  });

  final String reservationId;
  final int amountCents;
  final DateTime releasedOn;
}

final class AccountFundsReleased {
  const AccountFundsReleased({
    required this.reservationId,
    required this.amountCents,
    required this.releasedOn,
  });

  final String reservationId;
  final int amountCents;
  final DateTime releasedOn;

  Map<String, Object?> toJson() => {
    'reservationId': reservationId,
    'amountCents': amountCents,
    'releasedOn': releasedOn.toIso8601String(),
  };

  factory AccountFundsReleased.fromJson(Map<String, Object?> json) =>
      AccountFundsReleased(
        reservationId: json['reservationId']! as String,
        amountCents: json['amountCents']! as int,
        releasedOn: DateTime.parse(json['releasedOn']! as String),
      );
}

/// 一笔预计收入承诺覆盖某项支出。没有实际到账前，它只是条件性来源。
final class IncomeFundingCoverage {
  IncomeFundingCoverage({
    required this.id,
    required this.needId,
    required this.inflowNodeId,
    required this.amountCents,
    required DateTime expectedOn,
    this.commitment = CommitmentKind.discretionary,
  }) : expectedOn = planBudgetDay(expectedOn);

  final String id;
  final String needId;
  final String inflowNodeId;
  final int amountCents;
  final DateTime expectedOn;
  final CommitmentKind commitment;

  Map<String, Object?> toJson() => {
    'id': id,
    'needId': needId,
    'inflowNodeId': inflowNodeId,
    'amountCents': amountCents,
    'expectedOn': expectedOn.toIso8601String(),
    'commitment': commitment.name,
  };

  factory IncomeFundingCoverage.fromJson(Map<String, Object?> json) =>
      IncomeFundingCoverage(
        id: json['id']! as String,
        needId: json['needId']! as String,
        inflowNodeId: json['inflowNodeId']! as String,
        amountCents: json['amountCents']! as int,
        expectedOn: DateTime.parse(json['expectedOn']! as String),
        commitment:
            CommitmentKind.values.asNameMap()[json['commitment']] ??
            CommitmentKind.discretionary,
      );
}

final class CoverPlanFundingNeed {
  const CoverPlanFundingNeed({
    required this.needId,
    required this.inflowNodeId,
    required this.amountCents,
    required this.expectedOn,
  });

  final String needId;
  final String inflowNodeId;
  final int amountCents;
  final DateTime expectedOn;
}

enum PlanSettlementKind { incomeReceived, expensePaid }

final class PlanSettlementConfirmed {
  PlanSettlementConfirmed({
    required this.id,
    required this.kind,
    required this.nodeId,
    required this.accountId,
    required this.amountCents,
    required DateTime occurredOn,
    required this.ledgerTxnId,
    this.needId,
    this.reservationId,
  }) : occurredOn = planBudgetDay(occurredOn);

  final String id;
  final PlanSettlementKind kind;
  final String nodeId;
  final String accountId;
  final int amountCents;
  final DateTime occurredOn;
  final String ledgerTxnId;
  final String? needId;
  final String? reservationId;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'nodeId': nodeId,
    'accountId': accountId,
    'amountCents': amountCents,
    'occurredOn': occurredOn.toIso8601String(),
    'ledgerTxnId': ledgerTxnId,
    if (needId != null) 'needId': needId,
    if (reservationId != null) 'reservationId': reservationId,
  };

  factory PlanSettlementConfirmed.fromJson(Map<String, Object?> json) =>
      PlanSettlementConfirmed(
        id: json['id']! as String,
        kind: PlanSettlementKind.values.byName(json['kind']! as String),
        nodeId: json['nodeId']! as String,
        accountId: json['accountId']! as String,
        amountCents: json['amountCents']! as int,
        occurredOn: DateTime.parse(json['occurredOn']! as String),
        ledgerTxnId: json['ledgerTxnId']! as String,
        needId: json['needId'] as String?,
        reservationId: json['reservationId'] as String?,
      );
}

final class ConfirmPlanIncomeReceived {
  const ConfirmPlanIncomeReceived({
    required this.nodeId,
    required this.accountId,
    required this.amountCents,
    required this.occurredOn,
    this.counterparty = '',
    this.description = '',
  });

  final String nodeId;
  final String accountId;
  final int amountCents;
  final DateTime occurredOn;
  final String counterparty;
  final String description;
}

final class ConfirmPlanExpensePaid {
  const ConfirmPlanExpensePaid({
    required this.nodeId,
    required this.accountId,
    required this.amountCents,
    required this.occurredOn,
    this.needId,
    this.reservationId,
    this.counterparty = '',
    this.description = '',
  });

  final String nodeId;
  final String accountId;
  final int amountCents;
  final DateTime occurredOn;
  final String? needId;
  final String? reservationId;
  final String counterparty;
  final String description;
}
