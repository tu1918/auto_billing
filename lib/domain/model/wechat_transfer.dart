/// 微信转账的派生视图。转账身份由首次观察到的来源 raw 决定；匹配在
/// 派生层实时计算，不冻结进事件日志。
library;

enum WechatTransferDirection { outgoing, incoming }

enum WechatTransferEventKind { intent, initiated, confirmed, refunded, expired }

/// 原支出与退款到账两条流水的关系。退款折叠与详情跳转都从这里来，
/// 不复用 `TransferGroup`（同账户两条腿会被配对逻辑跳过）。
final class RefundLink {
  const RefundLink({required this.originalTxnId, required this.refundTxnId});

  final String originalTxnId;
  final String refundTxnId;
}

final class WechatTransferView {
  const WechatTransferView({
    required this.transferId,
    required this.state,
    required this.amountCents,
    required this.occurredAt,
    required this.counterparty,
    required this.sourceRawId,
    this.accountHint,
    this.accountInferred = false,
    this.timeInferred = false,
    this.originalTxnId,
    this.refundTxnId,
    this.refundAccountHint,
    this.receivedAt,
    this.refundedAt,
  });

  final String transferId;

  /// initiated / confirmed / refunded / expired。
  final WechatTransferEventKind state;
  final int? amountCents;
  final DateTime occurredAt;
  final String counterparty;
  final String sourceRawId;
  final String? accountHint;
  final bool accountInferred;

  /// 支付成功页没有转账时间，先用观察时刻占位；详情页到达后用真实时间校正。
  final bool timeInferred;

  /// 已生成的原支出与反向流入；账户或金额缺省时可能还没有对应流水。
  final String? originalTxnId;
  final String? refundTxnId;

  /// 退还页写明的到账账户（「退还至 / 到账账户」）；为空时按原路退回。
  final String? refundAccountHint;

  /// 对方收款页写明的实际收款时间。
  final DateTime? receivedAt;

  /// 首次观察到退还 / 过期终态的时间，用来在确认期间冲减原支出。
  final DateTime? refundedAt;

  bool get accountMissing => (accountHint ?? '').isEmpty;
  bool get amountMissing => amountCents == null;
}

/// 一条还没匹配上的终态事件：收款桶与退款桶共用，靠 kind 区分。
final class WechatTransferNotice {
  const WechatTransferNotice({
    required this.kind,
    required this.sourceRawId,
    required this.recordedAt,
    required this.occurredAt,
    this.amountCents,
    this.counterparty = '',
    this.candidateTransferIds = const [],
    this.receivedAt,
    this.sourceRawIds = const [],
  });

  final WechatTransferEventKind kind;

  /// 用户操作的稳定主来源；重复打开页面的其他 raw 见 [sourceRawIds]。
  final String sourceRawId;

  /// 采集时间，只用于去重时间窗，不直接展示为实际事件时间。
  final DateTime recordedAt;

  /// 页面写明的实际转账时间。
  final DateTime occurredAt;

  /// 页面写明的实际收款时间；通知没有该字段。
  final DateTime? receivedAt;

  final int? amountCents;
  final String counterparty;
  final List<String> candidateTransferIds;

  /// 同一页面被重复打开产生的所有 raw；包含 [sourceRawId]。
  final List<String> sourceRawIds;
}

/// 转账前确认页观察到的账户与意图，只用于注册账户和补发起页账户。
final class WechatTransferIntent {
  const WechatTransferIntent({
    required this.at,
    required this.counterparty,
    required this.amountCents,
    this.accountHint,
  });

  final DateTime at;
  final String counterparty;
  final int amountCents;
  final String? accountHint;
}

final class WechatTransferState {
  const WechatTransferState({
    required this.transfers,
    required this.received,
    required this.refunded,
    required this.refunds,
    required this.intents,
  });

  const WechatTransferState.empty()
    : transfers = const [],
      received = const [],
      refunded = const [],
      refunds = const [],
      intents = const [];

  /// 所有已解析转账（含终态），供派生生成流水。
  final List<WechatTransferView> transfers;

  /// 收款桶：未匹配的对方已收款事件。
  final List<WechatTransferNotice> received;

  /// 退款桶：未匹配的已退还 / 已过期事件。
  final List<WechatTransferNotice> refunded;

  final List<RefundLink> refunds;

  /// 意图页，供派生层建未注册账户。
  final List<WechatTransferIntent> intents;
}

const wechatTransferExpiry = Duration(hours: 24);
const wechatTransferExpiryTolerance = Duration(seconds: 30);
const wechatTransferIntentWindow = Duration(minutes: 10);

/// 支付成功页只有截图时刻可用，和真实转账时间差的是「页面出现到截图」这段延迟，
/// 只有几秒到几十秒；真实样本是 13 秒。窗口按这个量级收紧，避免把几分钟后
/// 另一笔同额转账认成同一笔。
const wechatTransferResultWindow = Duration(minutes: 1);

/// 微信过期/退还通知与页面按转账时间 + 24 小时比对时的误差窗口。
const wechatTransferDuplicateWindow = Duration(hours: 25);

String wechatTransferTxnId(String transferId, {bool refund = false}) =>
    'txn:wechat:$transferId:${refund ? 'refund' : 'out'}';
