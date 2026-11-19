import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/derive.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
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
    expect(draft.accountInferred, isFalse);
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

  test('N-06 支付宝交易提醒用「支出」表示付款', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '交易提醒\n你有一笔47.40元的支出，点击领取12个支付宝积分。',
      recordedAt: recordedAt,
    );
    final draft = result.drafts.single;
    expect(draft.amountCents, 4740);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '支付宝余额');
    expect(draft.accountInferred, isTrue);
  });

  test('N-07 支付宝小额支出的 0.10 元也能识别', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '交易提醒\n你有一笔0.10元的支出',
      recordedAt: recordedAt,
    );
    expect(result.drafts.single.amountCents, 10);
  });

  test('N-08 全角￥与人民币写法都能当金额', () {
    final yuan = parseNotify(
      CaptureKind.wechatNotify,
      '微信支付\n已支付￥2.00',
      recordedAt: recordedAt,
    );
    expect(yuan.drafts.single.amountCents, 200);

    final rmb = parseNotify(
      CaptureKind.alipayNotify,
      '支付宝 消费 RMB 23.45 收款方 便利店',
      recordedAt: recordedAt,
    );
    expect(rmb.drafts.single.amountCents, 2345);
  });

  test('N-09 待支付、失败与验证码不记账', () {
    for (final text in [
      '交易提醒\n订单待支付20.00元',
      '微信支付\n支付失败 ¥20.00',
      '支付宝\n验证码 123456，订单 20.00元',
    ]) {
      final result = parseNotify(
        CaptureKind.alipayNotify,
        text,
        recordedAt: recordedAt,
      );
      expect(result.drafts, isEmpty, reason: text);
    }
  });

  test('N-10 收到转账是流入，积分数字不抢金额', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '支付宝\n你收到一笔转账 12.00元，点击领取12个积分',
      recordedAt: recordedAt,
    );
    final draft = result.drafts.single;
    expect(draft.direction, Direction.inflow);
    expect(draft.amountCents, 1200);
  });

  test('N-11 小荷包资金变动提醒', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '小荷包资金变动提醒\n小林消费了12.80元',
      recordedAt: recordedAt,
    );
    expect(result.drafts.single.amountCents, 1280);
  });

  test('N-12 标题是交易提醒时方向按支出兜底', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '交易提醒\n47.40元',
      recordedAt: recordedAt,
    );
    expect(result.drafts.single.direction, Direction.outflow);
  });

  test('N-13 支付宝组合支付只取第一个真实出资账户', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '交易提醒\n你已成功付款47.40元 收款方 北京火山引擎 付款方式 账户余额&支付宝小荷包(水电煤气（250）)',
      recordedAt: recordedAt,
    );
    expect(result.drafts.single.accountHint, '账户余额');
  });

  test('N-14 支付宝余额充值是入账的资金转移，不计入支出', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '支付宝\n充值成功5.00元 付款方式 工商银行储蓄卡(5590)',
      recordedAt: recordedAt,
    );

    final draft = result.drafts.single;
    expect(draft.amountCents, 500);
    expect(draft.direction, Direction.inflow);
    expect(draft.accountHint, '支付宝余额');
    expect(draft.flowHint, FlowHint.transfer);
    expect(flowKindOf(draft), FlowKind.transfer);
    // 付款卡是转移的另一端：派生层靠它补镜像腿并成组。
    expect(draft.counterparty, '工商银行储蓄卡(5590)');
    expect(draft.counterpartyExplicit, isFalse);
  });

  test('N-14b 支付方式不是对方，真正的收款方不会被漏掉', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '交易提醒\n你已成功付款47.40元 付款方式 账户余额 收款方 北京火山引擎',
      recordedAt: recordedAt,
    );

    final draft = result.drafts.single;
    expect(draft.counterparty, '北京火山引擎');
    expect(draft.counterpartyExplicit, isTrue);
  });

  test('N-14c 带全称/名称后缀的对方标签取标签后的值', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '交易提醒\n你已成功付款12.00元 收款方全称 某某科技有限公司',
      recordedAt: recordedAt,
    );

    expect(result.drafts.single.counterparty, '某某科技有限公司');
  });

  test('N-15 话费充值仍然是支出，不当作账户间转移', () {
    final result = parseNotify(
      CaptureKind.alipayNotify,
      '支付宝\n话费充值成功50.00元',
      recordedAt: recordedAt,
    );

    final draft = result.drafts.single;
    expect(draft.direction, Direction.outflow);
    expect(draft.flowHint, FlowHint.none);
    expect(flowKindOf(draft), FlowKind.expense);
  });

  test('N-16 支付宝卡包的红包失效提醒不是支出', () {
    for (final text in ['支付宝卡包\n你有淘宝闪购20元红包今晚失效', '支付宝\n3元话费券即将过期，点击使用']) {
      final result = parseNotify(
        CaptureKind.alipayNotify,
        text,
        recordedAt: recordedAt,
      );
      expect(result.drafts, isEmpty, reason: text);
      expect(result.issues.single.message, contains('不是支付通知'));
    }
  });

  test('N-17 标题像支付入口的营销提醒也不记账', () {
    final result = parseNotify(
      CaptureKind.wechatNotify,
      '微信支付\n你有3元优惠券即将过期，点击领取',
      recordedAt: recordedAt,
    );
    expect(result.drafts, isEmpty);
    expect(result.issues.single.message, contains('不是支付通知'));
  });

  test('N-18 会员已续费是支出，对方取服务号标题', () {
    final result = parseNotify(
      CaptureKind.wechatNotify,
      '腾讯视频\n已续费 ￥15.0',
      recordedAt: recordedAt,
    );

    final draft = result.drafts.single;
    expect(draft.amountCents, 1500);
    expect(draft.direction, Direction.outflow);
    expect(draft.counterparty, '腾讯视频');
    expect(draft.accountHint, '微信零钱');
    expect(draft.accountInferred, isTrue);
  });

  test('N-19 续费提醒、即将续费与续费失败都不是已发生流水', () {
    for (final text in [
      '续费提醒\n腾讯视频 15.00元',
      '微信支付\n即将续费 ￥15.0',
      '微信支付\n续费失败 ￥15.0',
    ]) {
      final result = parseNotify(
        CaptureKind.wechatNotify,
        text,
        recordedAt: recordedAt,
      );
      expect(result.drafts, isEmpty, reason: text);
      expect(result.issues.single.message, contains('不是支付通知'));
    }
  });

  test('N-20 标题是通用通道名时从正文取续费服务名', () {
    final result = parseNotify(
      CaptureKind.wechatNotify,
      '微信支付\n腾讯视频会员已续费 15.00元',
      recordedAt: recordedAt,
    );

    final draft = result.drafts.single;
    expect(draft.direction, Direction.outflow);
    expect(draft.amountCents, 1500);
    expect(draft.counterparty, '腾讯视频');
  });

  test('N-21 标题写着续费提醒但正文已续费时仍记账', () {
    final result = parseNotify(
      CaptureKind.wechatNotify,
      '续费提醒\n腾讯视频已续费 ￥15.0',
      recordedAt: recordedAt,
    );

    expect(result.drafts.single.direction, Direction.outflow);
    expect(result.drafts.single.amountCents, 1500);
  });

  test('N-22 真机聚合续费通知只记金额，不把通道名当对方', () {
    final result = parseNotify(
      CaptureKind.wechatNotify,
      '微信支付\n[2条]微信支付: 已续费¥24.00',
      recordedAt: recordedAt,
    );

    final draft = result.drafts.single;
    expect(draft.amountCents, 2400);
    expect(draft.direction, Direction.outflow);
    // 系统通知里没有商家与服务名，聊天卡片里的「有趣科技」不能凭空补。
    expect(draft.counterparty, '');
    expect(draft.accountHint, '微信零钱');
    expect(draft.accountInferred, isTrue);
  });

  test('N-23 开通自动续费不是扣款，带月费也不记账', () {
    final result = parseNotify(
      CaptureKind.wechatNotify,
      '微信支付\n[1条]微信支付: 你已开通一项自动续费服务 服务名称 ToDesk专业版每月自动续费 ￥24.00/月',
      recordedAt: recordedAt,
    );

    expect(result.drafts, isEmpty);
    expect(result.issues.single.message, contains('开通自动续费'));
  });
}
