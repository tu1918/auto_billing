import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/notify.dart';

final recordedAt = DateTime(2026, 11, 5, 12, 1);

void main() {
  test('N-01 微信支付凭证：付款', () {
    final result = parseNotify(
      CaptureKind.wechatNotify,
      '微信支付凭证 付款金额 ¥12.00 收款方 便利店 支付方式 零钱',
      recordedAt: recordedAt,
    );
    final draft = result.drafts.single;
    expect(draft.amountCents, 1200);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '零钱');
    expect(draft.counterparty, '便利店');
  });

  test('N-02 微信收款到账是流入', () {
    final result = parseNotify(
      CaptureKind.wechatNotify,
      '微信支付 收款到账 ¥5.00 付款方 张三',
      recordedAt: recordedAt,
    );
    expect(result.drafts.single.direction, Direction.inflow);
    expect(result.drafts.single.amountCents, 500);
  });

  test('N-03 支付宝付款通知', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '支付宝 你已成功付款 12.00元 收款方 某某',
      recordedAt: recordedAt,
    );
    final draft = result.drafts.single;
    expect(draft.direction, Direction.outflow);
    expect(draft.amountCents, 1200);
    expect(draft.counterparty, '某某');
  });

  test('N-04 无法识别的通知产出 issue 而不是崩溃', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '你的快递已到驿站',
      recordedAt: recordedAt,
    );
    expect(result.drafts, isEmpty);
    expect(result.issues.single.message, contains('未识别'));
  });

  test('N-05 缺金额的通知不算一笔流水', () {
    final result = parseNotify(
      CaptureKind.wechatNotify,
      '微信支付凭证',
      recordedAt: recordedAt,
    );
    expect(result.drafts, isEmpty);
    expect(result.issues, hasLength(1));
  });
}
