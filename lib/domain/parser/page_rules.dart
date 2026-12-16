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
    this.allowAnyActivity = false,
    this.ocrActivityHints = const [],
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

  /// 放行这个包的任何 Activity。没有 Activity 样本的平台先用它收页面；
  /// 拿到支付页 Activity 后应改成 [activityHints]。
  final bool allowAnyActivity;

  /// 无障碍树是空的页面（微信转账、红包的自绘 UI）：按 Activity 片段
  /// 触发截图 OCR。识别结果仍按行文本进入同一套解析器。
  final List<String> ocrActivityHints;

  bool matchesActivity(String activity) {
    final lower = activity.toLowerCase();
    if (blockedActivityHints.any(lower.contains)) return false;
    if (activities.contains(activity)) return true;
    if (allowAnyActivity) return true;
    return activityHints.any(activity.contains);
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
  '等待确认收货',
  '充值成功',
];

/// 用户取消付款的结果页。这类页面没有成功词，传输层单独放行，
/// 解析层只用来清空「当前识别的账户」，不生成流水。
const paymentCancelPrompts = [
  '支付已取消',
  '已取消支付',
  '支付取消',
  '付款已取消',
  '已取消付款',
  '交易已取消',
  '交易取消',
  '交易已关闭',
  '交易关闭',
];

bool isPaymentCancelText(String text) =>
    paymentCancelPrompts.any(text.contains);

bool isPaymentCancelPage(Iterable<String> lines) =>
    lines.any(isPaymentCancelText);

/// 密码、验证码页面不采正文。业务性的「支付失败」「待支付」留给
/// `parsePaymentPage` 判断，不在传输层拦，避免两边规则漂移。
const pagePrivacyWords = ['密码', '验证码'];

/// 识别渠道用的词：一方面生成 iOS 适配层的 `page_words_ios.json`，另一方面给
/// 用户主动提交的截图（Android 分享、iOS 分享扩展与快捷指令）推断渠道——
/// 这类输入没有前台包名，只能按页面文字定渠道。
const channelKeywords = <String, List<String>>{
  'wechat': ['微信支付', '零钱', '微信转账', '转账给', '收款时间', '微信红包', '已存入零钱'],
  'alipay': ['支付宝', '余额宝', '花呗', '小荷包', '交易号', '提现到'],
  'douyin': ['抖音支付', '抖音'],
};

/// 按渠道词给整页文字定渠道：命中词最多的渠道胜出，一个都没命中返回 null。
/// 只产出来源线索，不判断「是不是支付页」；解析不出证据仍由 Dart 出
/// `unrecognized` 诊断，不在这里拦。
String? channelHintOfLines(Iterable<String> lines) {
  final text = lines.join('\n');
  if (text.trim().isEmpty) return null;
  String? best;
  var bestHits = 0;
  channelKeywords.forEach((channel, keywords) {
    final hits = keywords.where(text.contains).length;
    if (hits > bestHits) {
      bestHits = hits;
      best = channel;
    }
  });
  return best;
}

const iosTransferDetailWords = ['转账给', '收款时间', '待你收款', '已存入零钱'];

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
    // 这几个页面文字完全不进无障碍树（节点数恒为 1），只能靠截图识别。
    ocrActivityHints: ['.remittance.', '.luckymoney.'],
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
  PageSource(
    packageName: 'com.ss.android.ugc.aweme',
    channel: 'douyin',
    label: '抖音支付',
    defaultAccount: '抖音余额',
    // 账单详情跑在 Bullet 容器里；首页、直播、启动页都不采。
    activityHints: ['BulletContainerActivity'],
  ),

  // 常见消费平台先整包放行，用来收集真实页面结构：传输层仍然要求
  // 提示词 + 数字，只会读像支付结果的页面；被拒但像单笔账单的页面
  // 会写进导出的页面样本，供后续补适配文件或收窄到支付 Activity。
  PageSource(
    packageName: 'com.sankuai.meituan',
    channel: 'meituan',
    label: '美团',
    allowAnyActivity: true,
    defaultAccount: '美团余额',
  ),
  PageSource(
    packageName: 'com.sankuai.meituan.takeoutnew',
    channel: 'meituan',
    label: '美团外卖',
    allowAnyActivity: true,
    defaultAccount: '美团余额',
  ),
  PageSource(
    packageName: 'com.jingdong.app.mall',
    channel: 'jd',
    label: '京东',
    allowAnyActivity: true,
    defaultAccount: '京东余额',
  ),
  PageSource(
    packageName: 'com.taobao.taobao',
    channel: 'taobao',
    label: '淘宝',
    allowAnyActivity: true,
    defaultAccount: '支付宝余额',
  ),
  PageSource(
    packageName: 'com.taobao.idlefish',
    channel: 'idlefish',
    label: '闲鱼',
    allowAnyActivity: true,
    defaultAccount: '支付宝余额',
  ),
  PageSource(
    packageName: 'com.xunmeng.pinduoduo',
    channel: 'pinduoduo',
    label: '拼多多',
    allowAnyActivity: true,
    defaultAccount: '零钱',
  ),
  PageSource(
    packageName: 'com.xingin.xhs',
    channel: 'xiaohongshu',
    label: '小红书',
    allowAnyActivity: true,
    defaultAccount: '支付宝余额',
  ),
  PageSource(
    packageName: 'me.ele',
    channel: 'ele',
    label: '饿了么',
    allowAnyActivity: true,
    defaultAccount: '支付宝余额',
  ),
  PageSource(
    packageName: 'ctrip.android.view',
    channel: 'ctrip',
    label: '携程',
    allowAnyActivity: true,
    defaultAccount: '支付宝余额',
  ),
  PageSource(
    packageName: 'com.MobileTicket',
    channel: 'rail12306',
    label: '铁路12306',
    allowAnyActivity: true,
    defaultAccount: '支付宝余额',
  ),
  PageSource(
    packageName: 'tv.danmaku.bili',
    channel: 'bilibili',
    label: '哔哩哔哩',
    allowAnyActivity: true,
    defaultAccount: '支付宝余额',
  ),
  PageSource(
    packageName: 'com.smile.gifmaker',
    channel: 'kuaishou',
    label: '快手',
    allowAnyActivity: true,
    defaultAccount: '支付宝余额',
  ),
  PageSource(
    packageName: 'com.sdu.didi.psnger',
    channel: 'didi',
    label: '滴滴出行',
    allowAnyActivity: true,
    defaultAccount: '支付宝余额',
  ),
  PageSource(
    packageName: 'com.dianping.v1',
    channel: 'dianping',
    label: '大众点评',
    allowAnyActivity: true,
    defaultAccount: '美团余额',
  ),

  // iOS 的来源 key：没有 Android 包名与 Activity，页面类型由适配层判定后
  // 随事件传入；这里只提供渠道、默认账户与余额充值规则。
  PageSource(
    packageName: 'ios.wechat',
    channel: 'wechat',
    label: '微信支付',
    defaultAccount: '零钱',
    allowAnyActivity: true,
  ),
  PageSource(
    packageName: 'ios.alipay',
    channel: 'alipay',
    label: '支付宝',
    defaultAccount: '支付宝余额',
    allowAnyActivity: true,
    appliesBalanceRecharge: true,
  ),
  PageSource(
    packageName: 'ios.douyin',
    channel: 'douyin',
    label: '抖音支付',
    defaultAccount: '抖音余额',
    allowAnyActivity: true,
  ),
];

PageSource? pageSourceOf(String packageName) {
  for (final source in pageSources) {
    if (source.packageName == packageName) return source;
  }
  return null;
}

/// 手动输入没有真实前台包名，只能带一个来源提示。提示支持 iOS key
/// （`ios.wechat`）、渠道名（`wechat`）和展示名（`微信支付`）。
PageSource? pageSourceFromHint(String? hint) {
  final normalized = hint?.trim().toLowerCase();
  if (normalized == null || normalized.isEmpty) return null;
  final key = normalized.replaceFirst(RegExp(r'^ios\.'), '');

  PageSource? channelMatch;
  for (final source in pageSources) {
    final label = source.label.toLowerCase();
    final matchesHint =
        source.packageName.toLowerCase() == key ||
        source.channel.toLowerCase() == key ||
        label == normalized ||
        (key.length >= 2 &&
            (label.startsWith(key) ||
                key.startsWith(label) && label.length >= 2));
    if (matchesHint) {
      // iOS key 优先于 Android 包名，这样得到 allowAnyActivity 的 iOS 配置。
      if (source.packageName.startsWith('ios.')) return source;
      channelMatch ??= source;
    }
  }
  return channelMatch;
}

/// 来源提示也解不出来时，手动页仍按通用来源解析金额、时间、对方和单号；
/// 账户留成未读，由用户确认。
final PageSource manualPageSource = const PageSource(
  packageName: 'manual.page',
  channel: 'manual',
  label: '手动截图',
  defaultAccount: '待确认账户',
  allowAnyActivity: true,
);
