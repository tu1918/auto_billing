import 'wechat_transfer.dart';

/// 微信转账的终态通知。通知常只有「对方已收款 / 已退还 / 已过期」，
/// 不带对方、金额、单号与转账时间；这里只产出状态与观察时刻，
/// 匹配交给派生层。
WechatTransferObservation? parseWechatTransferNotify(
  String payload, {
  required DateTime recordedAt,
}) {
  final text = normalizeWechatOcr(payload)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (!text.contains('微信转账') && !text.contains('[转账]')) return null;
  // 待收款还不是终态；收到转账 / 收款到账 是对方转入，交给通用解析器。
  if (text.contains('待收款') ||
      text.contains('待你收款') ||
      text.contains('收到转账') ||
      text.contains('收款到账')) {
    return null;
  }

  final WechatTransferEventKind kind;
  if (text.contains('已过期')) {
    kind = WechatTransferEventKind.expired;
  } else if (text.contains('已退还') || text.contains('已退回')) {
    kind = WechatTransferEventKind.refunded;
  } else if (text.contains('已收款') || text.contains('已被接收')) {
    kind = WechatTransferEventKind.confirmed;
  } else {
    return null;
  }

  return WechatTransferObservation(
    kind: kind,
    direction: WechatTransferDirection.outgoing,
    occurredAt: recordedAt,
    counterparty: '',
  );
}
