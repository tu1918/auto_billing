/// 一项需求从哪里获得消费空间或资金。
sealed class FundingSource {
  const FundingSource();

  Map<String, Object?> toJson();

  static FundingSource fromJson(Map<String, Object?> json) {
    final type = json['type'];
    return switch (type) {
      'spendingAllowance' => SpendingAllowanceSource(
        json['budgetPlanId']! as String,
      ),
      'freeFunds' => const FreeFundsSource(),
      'expectedIncome' => ExpectedIncomeSource(
        json['flowId']! as String,
        DateTime.parse(json['occurrenceDate']! as String),
      ),
      _ => throw FormatException('未知的资金来源：$type'),
    };
  }
}

final class SpendingAllowanceSource extends FundingSource {
  const SpendingAllowanceSource(this.budgetPlanId);

  final String budgetPlanId;

  @override
  Map<String, Object?> toJson() => {
    'type': 'spendingAllowance',
    'budgetPlanId': budgetPlanId,
  };
}

final class FreeFundsSource extends FundingSource {
  const FreeFundsSource();

  @override
  Map<String, Object?> toJson() => const {'type': 'freeFunds'};
}

final class ExpectedIncomeSource extends FundingSource {
  const ExpectedIncomeSource(this.flowId, this.occurrenceDate);

  final String flowId;
  final DateTime occurrenceDate;

  @override
  Map<String, Object?> toJson() => {
    'type': 'expectedIncome',
    'flowId': flowId,
    'occurrenceDate': occurrenceDate.toIso8601String(),
  };
}

/// 对一项需求的明确资金安排。区间左闭右开，金额是区间内的完整金额。
final class FundingAllocation {
  FundingAllocation({
    required this.id,
    required this.demandId,
    required this.source,
    required this.amountCents,
    required DateTime startsOn,
    required DateTime endsOn,
  }) : startsOn = _day(startsOn),
       endsOn = _day(endsOn) {
    if (amountCents <= 0) {
      throw ArgumentError.value(amountCents, 'amountCents', '金额必须大于 0');
    }
    if (!this.endsOn.isAfter(this.startsOn)) {
      throw ArgumentError('安排结束日必须晚于开始日');
    }
  }

  final String id;
  final String demandId;
  final FundingSource source;
  final int amountCents;
  final DateTime startsOn;
  final DateTime endsOn;

  Map<String, Object?> toJson() => {
    'id': id,
    'demandId': demandId,
    'source': source.toJson(),
    'amountCents': amountCents,
    'startsOn': startsOn.toIso8601String(),
    'endsOn': endsOn.toIso8601String(),
  };

  factory FundingAllocation.fromJson(Map<String, Object?> json) =>
      FundingAllocation(
        id: json['id']! as String,
        demandId: json['demandId']! as String,
        source: FundingSource.fromJson(json['source']! as Map<String, Object?>),
        amountCents: json['amountCents']! as int,
        startsOn: DateTime.parse(json['startsOn']! as String),
        endsOn: DateTime.parse(json['endsOn']! as String),
      );
}

DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
