/// 解析产出的候选流水，以及解析过程中的问题。二者都只是数据，不是异常。
enum Direction { inflow, outflow }

enum TxnStatus { ok, refunded, closed }

enum FlowHint { none, transfer, yieldIncome, investmentIn, investmentOut }

enum AccountType {
  wechatWallet,
  alipayWallet,
  bankCard,
  creditCard,
  huabei,
  investment,
  savingsPouch,
  cash,
  other,
  jdWallet,
  meituanWallet,
}

enum CaptureKind {
  wechatNotify,
  alipayNotify,
  bankSms,
  csvWechat,
  csvAlipay,
  csvPouch,
  csvJd,
  csvMeituan,
  wechatPage,
  alipayPage,
}

final class TxnDraft {
  const TxnDraft({
    required this.accountHint,
    required this.occurredAt,
    required this.amountCents,
    required this.direction,
    required this.counterparty,
    required this.description,
    required this.externalId,
    required this.status,
    required this.flowHint,
    required this.rowIndex,
    this.timeExplicit = false,
    this.counterpartyExplicit = false,
  });

  final String accountHint;
  final DateTime occurredAt;
  final int amountCents;
  final Direction direction;
  final String counterparty;
  final String description;
  final String? externalId;
  final TxnStatus status;
  final FlowHint flowHint;

  /// 在源文件中的 1-based 行号，供用户回查。
  final int rowIndex;

  /// 时间来自原文还是采集时刻。只有原文写了时间才算显式。
  final bool timeExplicit;

  /// 对方是否来自原文的商户/收款方字段，而不是解析器补的占位。
  final bool counterpartyExplicit;

  Map<String, Object?> toJson() => {
        'accountHint': accountHint,
        'occurredAt': occurredAt.toIso8601String(),
        'amountCents': amountCents,
        'direction': direction.name,
        'counterparty': counterparty,
        'description': description,
        'externalId': externalId,
        'status': status.name,
        'flowHint': flowHint.name,
        'rowIndex': rowIndex,
        'timeExplicit': timeExplicit,
        'counterpartyExplicit': counterpartyExplicit,
      };

  static TxnDraft fromJson(Map<String, Object?> json) => TxnDraft(
        accountHint: json['accountHint']! as String,
        occurredAt: DateTime.parse(json['occurredAt']! as String),
        amountCents: json['amountCents']! as int,
        direction: Direction.values.byName(json['direction']! as String),
        counterparty: json['counterparty']! as String,
        description: json['description']! as String,
        externalId: json['externalId'] as String?,
        status: TxnStatus.values.byName(json['status']! as String),
        flowHint: FlowHint.values.byName(json['flowHint']! as String),
        rowIndex: json['rowIndex']! as int,
        timeExplicit: json['timeExplicit'] as bool? ?? false,
        counterpartyExplicit: json['counterpartyExplicit'] as bool? ?? false,
      );
}

final class ParseIssue {
  const ParseIssue({
    required this.rowIndex,
    required this.field,
    required this.message,
  });

  final int rowIndex;
  final String field;
  final String message;

  Map<String, Object?> toJson() => {
        'rowIndex': rowIndex,
        'field': field,
        'message': message,
      };

  static ParseIssue fromJson(Map<String, Object?> json) => ParseIssue(
        rowIndex: json['rowIndex']! as int,
        field: json['field']! as String,
        message: json['message']! as String,
      );
}
