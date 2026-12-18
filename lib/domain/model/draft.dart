import 'time_window.dart';

/// 解析产出的候选流水，以及解析过程中的问题。二者都只是数据，不是异常。
enum Direction { inflow, outflow }

enum TxnStatus { ok, pending, refunded, closed }

enum FlowHint { none, transfer, yieldIncome, investmentIn, investmentOut }

/// 支付路径上的三层：平台订单、支付单、资金腿。账单导入与采集默认只带
/// 资金信息（leg），只有明确写着订单或支付的来源才标上层。
enum PaymentLayer { order, payment, leg }

enum AccountType {
  wechatWallet,
  alipayWallet,
  bankCard,
  creditCard,
  huabei,

  /// 他人垫付：别人替我先垫着的钱。记支出选它，支出进报表，
  /// 这个账户的欠款增加；还钱是一笔转到它的资金转移，不计支出。
  /// 不参与账户名关键词推断。
  othersAdvance,
  investment,
  savingsPouch,
  cash,
  other,
  jdWallet,
  meituanWallet,
  douyinWallet,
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
  csvDouyin,
  wechatPage,
  alipayPage,

  /// 其它平台的支付结果页；平台信息在 meta.package 里。
  page,

  /// 用户切换付款方式时产生的独立观察事件。
  paymentMethod,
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
    this.timeWindow,
    this.counterpartyExplicit = false,
    this.accountInferred = false,
    this.layer = PaymentLayer.leg,
    this.matchTime,
    this.parentExternalId,
    this.channel,
    this.visitId,
    this.enrichmentOnly = false,
    this.categoryHint,
    this.amountCandidatesCents = const [],
  });

  final String accountHint;
  final DateTime occurredAt;
  final int amountCents;

  /// 页面同时出现多个可信金额、无法自动裁决时保留全部候选。
  /// 此时 [amountCents] 为 0，等用户在待入账卡片里选定后再锁定。
  final List<int> amountCandidatesCents;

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

  /// 真实发生时间可能落在的区间。为空表示没有可信时间，不参与同笔判定；
  /// 旧记录没有这个字段时，按 [timeExplicit] 回退成单点区间。
  final TimeWindow? timeWindow;

  TimeWindow? get effectiveTimeWindow =>
      timeWindow ?? (timeExplicit ? TimeWindow.point(occurredAt) : null);

  /// 对方是否来自原文的商户/收款方字段，而不是解析器补的占位。
  final bool counterpartyExplicit;

  /// 账户是解析器补的兜底，原文没有识别到具体账户。这类流水先记为未读，
  /// 用户读过之后才落到应用默认账户上。
  final bool accountInferred;

  /// 这笔记录在支付路径上的层。旧数据没有这个字段时按资金腿处理。
  final PaymentLayer layer;

  /// 跨层匹配用的时间：订单取「创建时间」，避免下单与付款跨分钟后配不上。
  final DateTime? matchTime;

  /// 上家的交易号（例如订单的商家单号），有强键时优先按强键匹配。
  final String? parentExternalId;

  /// 渠道标识：alipay / wechat / meituan 等，供跨层匹配时排除不同渠道。
  final String? channel;

  /// 页面停留标识。同一 visit 的多次读取（展开、详情页）归到同一笔。
  final String? visitId;

  /// 这条记录只补充字段，不生成自己的流水。
  final bool enrichmentOnly;

  /// 账单原文里的分类：支付宝「交易分类」、微信「交易类型」等。
  /// 只用于展示与自动归类，不反推收支方向。
  final String? categoryHint;

  bool get needsAmountChoice =>
      amountCents <= 0 && amountCandidatesCents.length > 1;

  TxnDraft copyWith({String? accountHint, bool? accountInferred}) => TxnDraft(
    accountHint: accountHint ?? this.accountHint,
    occurredAt: occurredAt,
    amountCents: amountCents,
    direction: direction,
    counterparty: counterparty,
    description: description,
    externalId: externalId,
    status: status,
    flowHint: flowHint,
    rowIndex: rowIndex,
    timeExplicit: timeExplicit,
    timeWindow: timeWindow,
    counterpartyExplicit: counterpartyExplicit,
    accountInferred: accountInferred ?? this.accountInferred,
    layer: layer,
    matchTime: matchTime,
    parentExternalId: parentExternalId,
    channel: channel,
    visitId: visitId,
    enrichmentOnly: enrichmentOnly,
    categoryHint: categoryHint,
    amountCandidatesCents: amountCandidatesCents,
  );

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
    'timeWindow': timeWindow?.toJson(),
    'counterpartyExplicit': counterpartyExplicit,
    'accountInferred': accountInferred,
    'layer': layer.name,
    'matchTime': matchTime?.toIso8601String(),
    'parentExternalId': parentExternalId,
    'channel': channel,
    'visitId': visitId,
    'enrichmentOnly': enrichmentOnly,
    'categoryHint': categoryHint,
    'amountCandidatesCents': amountCandidatesCents,
  };

  static TxnDraft fromJson(Map<String, Object?> json) {
    final occurredAt = DateTime.parse(json['occurredAt']! as String);
    final timeExplicit = json['timeExplicit'] as bool? ?? false;
    return TxnDraft(
      accountHint: json['accountHint']! as String,
      occurredAt: occurredAt,
      amountCents: json['amountCents']! as int,
      direction: Direction.values.byName(json['direction']! as String),
      counterparty: json['counterparty']! as String,
      description: json['description']! as String,
      externalId: json['externalId'] as String?,
      status: TxnStatus.values.byName(json['status']! as String),
      flowHint: FlowHint.values.byName(json['flowHint']! as String),
      rowIndex: json['rowIndex']! as int,
      timeExplicit: timeExplicit,
      timeWindow:
          TimeWindow.fromJson(json['timeWindow']) ??
          (timeExplicit ? TimeWindow.point(occurredAt) : null),
      counterpartyExplicit: json['counterpartyExplicit'] as bool? ?? false,
      accountInferred: json['accountInferred'] as bool? ?? false,
      layer: PaymentLayer.values.byName(
        json['layer'] as String? ?? PaymentLayer.leg.name,
      ),
      matchTime: json['matchTime'] == null
          ? null
          : DateTime.parse(json['matchTime']! as String),
      parentExternalId: json['parentExternalId'] as String?,
      channel: json['channel'] as String?,
      visitId: json['visitId'] as String?,
      enrichmentOnly: json['enrichmentOnly'] as bool? ?? false,
      categoryHint: json['categoryHint'] as String?,
      amountCandidatesCents: [
        for (final value
            in json['amountCandidatesCents'] as List<Object?>? ?? const [])
          if (value is int) value,
      ],
    );
  }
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
