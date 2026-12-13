import 'payment_method.dart';

/// 页面类型。由系统适配层判定后随事件传入；核心层不再用包名或 Activity
/// 推断页面类型。`null` 表示旧事件没有携带，解析器按原有规则回退。
enum PageKind {
  result,
  transferDetail,
  detail,
  history,
  cancel,
  unknown;

  static PageKind? fromName(String? name) {
    if (name == null || name.isEmpty) return null;
    return values.asNameMap()[name];
  }
}

/// 支付结果页被无障碍服务读到的可见文本。
///
/// 只保留页面语义，不带截图、像素或采集通道信息，解析器因此仍是纯 Dart。
final class PaymentPageText {
  const PaymentPageText({
    required this.packageName,
    required this.activity,
    required this.lines,
    this.hiddenLines = const [],
    this.visitId,
    this.orderId,
    this.pageKind,
    this.enrichment = false,
    this.paymentMethodHint,
    this.sourceHint,
    this.manualRecognition = false,
  });

  /// 页面所属应用包名，用来区分微信与支付宝。
  ///
  /// iOS 上是适配层给的来源 key（如 `ios.wechat`），核心只拿它查来源配置，
  /// 不解释其含义。
  final String packageName;

  /// 页面所属 Activity，供采集侧筛选结果页。
  final String activity;

  /// 自上而下读到的可见文本，一行一个节点。
  final List<String> lines;

  /// 同一次页面读取里不可见的节点文本。只用于补全订单号、时间这类
  /// 标识字段，不参与金额、方向与对方判断。
  final List<String> hiddenLines;

  /// 同一次页面停留的标识，用于把重复读取归到同一次访问。
  final String? visitId;

  /// 采集侧已经读到的订单号（如从页面 URL 解析），解析器优先用页面文本。
  final String? orderId;

  /// 页面类型，由适配层判定。
  final PageKind? pageKind;

  /// 详情页、展开后的同一结果页只补充字段，不生成新流水。
  final bool enrichment;

  /// 最近一次识别到的付款方式；结果页没有显式方式时用来补账户。
  final PaymentMethodObservation? paymentMethodHint;

  /// 手动截图/粘贴文本携带的来源提示。它不是应用上下文，只由通用解析器
  /// 用来查来源配置；解析失败时不阻断整页其它字段识别。
  final String? sourceHint;

  /// 用户主动交给 App 的页面（iOS 截图、后续 Android 手动识别）。
  /// 这类输入没有 Activity 与前台包名，解析器允许落到通用来源。
  final bool manualRecognition;
}
