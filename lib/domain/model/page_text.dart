/// 支付结果页被无障碍服务读到的可见文本。
///
/// 只保留页面语义，不带截图、像素或采集通道信息，解析器因此仍是纯 Dart。
final class PaymentPageText {
  const PaymentPageText({
    required this.packageName,
    required this.activity,
    required this.lines,
    this.visitId,
    this.orderId,
  });

  /// 页面所属应用包名，用来区分微信与支付宝。
  final String packageName;

  /// 页面所属 Activity，供采集侧筛选结果页。
  final String activity;

  /// 自上而下读到的可见文本，一行一个节点。
  final List<String> lines;

  /// 同一次页面停留的标识，用于把重复读取归到同一次访问。
  final String? visitId;

  /// 采集侧已经读到的订单号（如从页面 URL 解析），解析器优先用页面文本。
  final String? orderId;
}
