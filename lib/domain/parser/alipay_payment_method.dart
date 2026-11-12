/// 组合支付时支付宝把多段付款方式用 `&` 连在一起，例如
/// 「工商银行储蓄卡(5590)&碰一下立减&晚餐到店红包」。
final _separator = RegExp(r'\s*[&＋+]\s*');

/// 减免项不是账户：红包、立减、优惠券只降低实付金额，不产生资金腿。
const _discountWords = [
  '红包',
  '立减',
  '随机减',
  '优惠',
  '折扣',
  '抵价券',
  '抵用券',
  '代金券',
  '满减',
  '减免',
  '返现',
  '补贴',
  '抵扣',
  '积分',
  '权益',
];

List<String> splitAlipayPaymentMethods(String text) => [
  for (final part in text.split(_separator))
    if (part.trim().isNotEmpty) part.trim(),
];

bool isAlipayDiscount(String text) => _discountWords.any(text.contains);

/// 组合支付里真正出资的账户。账单只给总额、不给各段金额，所以多段
/// 出资时取第一段；只有优惠项时返回 null，由调用方回退到钱包默认账户。
String? alipayFundingAccountOf(String text) {
  for (final part in splitAlipayPaymentMethods(text)) {
    if (!isAlipayDiscount(part)) return part;
  }
  return null;
}
