import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/wechat_transfer.dart';
import 'package:flowledger/domain/parser/wechat_transfer_notify.dart';

final t0 = DateTime(2026, 11, 14, 10, 30);

void main() {
  test('N-01 无金额、无对方的「对方已收款」→ 终态观察', () {
    final observation = parseWechatTransferNotify(
      '微信转账\n对方已收款',
      recordedAt: t0,
    );
    expect(observation, isNotNull);
    expect(observation!.kind, WechatTransferEventKind.confirmed);
    expect(observation.direction, WechatTransferDirection.outgoing);
    expect(observation.counterparty, '');
    expect(observation.amountCents, isNull);
    expect(observation.accountHint, isNull);
    expect(observation.occurredAt, t0);
  });

  test('N-02 已退还 / 已过期通知（含 OCR 误字）', () {
    final refunded = parseWechatTransferNotify(
      '微信转账\n对方已退还',
      recordedAt: t0,
    );
    expect(refunded!.kind, WechatTransferEventKind.refunded);
    final expired = parseWechatTransferNotify('微信转账\n已过期', recordedAt: t0);
    expect(expired!.kind, WechatTransferEventKind.expired);
  });

  test('N-03 待收款与普通微信支付通知不走状态机', () {
    expect(
      parseWechatTransferNotify('微信转账\n待你收款', recordedAt: t0),
      isNull,
    );
    expect(
      parseWechatTransferNotify('微信支付\n付款成功 ¥12.00', recordedAt: t0),
      isNull,
    );
    expect(parseWechatTransferNotify('微信转账', recordedAt: t0), isNull);
  });

  test('N-04 真机「[转账] 已被接收」→ 对方已收款', () {
    final observation = parseWechatTransferNotify(
      '[转账] 已被接收',
      recordedAt: t0,
    );
    expect(observation, isNotNull);
    expect(observation!.kind, WechatTransferEventKind.confirmed);
    expect(observation.counterparty, '');
    expect(observation.amountCents, isNull);
  });
}
