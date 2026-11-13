// 页面识别规则。这里是唯一来源：Kotlin 的传输层粗筛在启动时通过
// `flowledger/capture` 注入同一份规则，不再各自维护。
//
// 新增平台或页面时，在 pageSources 里登记 package 与 Activity 规则，
// 并补上提示词；解析与粗筛会同时生效。

/// 一个来源 App 的页面规则。
final class PageSource {
  const PageSource({
    required this.packageName,
    required this.channel,
    required this.label,
    required this.defaultAccount,
    this.activities = const [],
    this.activityHints = const [],
    this.blockedActivityHints = const [],
    this.appliesBalanceRecharge = false,
  });

  final String packageName;

  /// 渠道标识：`wechat` / `alipay` 有专门的解析语义；
  /// 其他渠道写展示名，会直接显示在流水详情里。
  final String channel;

  /// 中文名，用于说明文案。
  final String label;

  /// 没有付款方式时的兜底账户。
  final String defaultAccount;

  /// 精确匹配的 Activity。
  final List<String> activities;

  /// 子串匹配的 Activity；为空时按整个包放行。
  final List<String> activityHints;

  /// 命中就排除的 Activity 片段（首页、聊天、消息列表）。
  final List<String> blockedActivityHints;

  /// 是否套用支付宝的余额充值规则：充值到余额是账户间转移。
  final bool appliesBalanceRecharge;

  List<String> get effectiveActivityHints =>
      activityHints.isEmpty ? [packageName] : activityHints;

  bool matchesActivity(String activity) {
    final lower = activity.toLowerCase();
    if (blockedActivityHints.any(lower.contains)) return false;
    if (activities.contains(activity)) return true;
    return effectiveActivityHints.any(activity.contains);
  }
}

const pagePrompts = [
  '支付成功',
  '付款成功',
  '交易成功',
  '转账成功',
  '对方已收款',
  '已被接收',
  '收款到账',
  '收款成功',
  '已支付',
  '支付完成',
  '付款完成',
  '已付款',
  '充值成功',
];

/// 密码、验证码页面不采正文。业务性的「支付失败」「待支付」留给
/// `parsePaymentPage` 判断，不在传输层拦，避免两边规则漂移。
const pagePrivacyWords = ['密码', '验证码'];

/// 用户从结果页点进「账单详情 / 交易详情」时，这些标题说明当前页是
/// 单笔详情，而不是历史列表；详情页只用来补字段，不单独记账。
const pageDetailTitles = ['账单详情', '交易详情', '订单详情', '支付详情', '转账详情', '收款详情'];

/// 「账单详情」「交易详情」是结果页上的入口链接，不能当拒绝词；历史页按 Activity 排除。
const pageHistoryActivityPattern =
    'detail|orderinfo|billhistory|transactionrecord';

const pageSources = [
  PageSource(
    packageName: 'com.tencent.mm',
    channel: 'wechat',
    label: '微信支付',
    defaultAccount: '零钱',
    activities: [
      'com.tencent.mm.framework.app.UIPageFragmentActivity',
      'com.tencent.mm.plugin.lite.ui.WxaLiteAppTransparentLiteUI',
      'com.tencent.mm.plugin.lite.ui.WxaLiteAppLiteUI',
    ],
    activityHints: [
      '.wallet.',
      '.wallet_core.',
      '.remittance.',
      '.wxpay.',
      '.webview.ui.tools.',
    ],
  ),
  PageSource(
    packageName: 'com.eg.android.AlipayGphone',
    channel: 'alipay',
    label: '支付宝',
    defaultAccount: '支付宝余额',
    activityHints: ['com.alipay.', 'com.eg.android.AlipayGphone.'],
    // 首页的 Activity 叫 AlipayLogin，消息卡片里会带「付款成功￥xx」，
    // 不排掉就会把几小时前的旧消息当成一笔新支付。
    blockedActivityHints: [
      'messagebox',
      'chat',
      'launcher',
      'conversation',
      'alipaylogin',
    ],
    appliesBalanceRecharge: true,
  ),
];

PageSource? pageSourceOf(String packageName) {
  for (final source in pageSources) {
    if (source.packageName == packageName) return source;
  }
  return null;
}
