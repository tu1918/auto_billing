import '../../domain/model/draft.dart';
import '../../domain/model/page_text.dart';
import '../../domain/model/payment_method.dart';
import '../../domain/parser/csv_result.dart';
import '../recognition/capture_recognizer.dart';
import '../../domain/recognition/recognition_result.dart';
import '../../domain/parser/notify.dart';
import '../../domain/parser/page_extension.dart';
import '../../domain/parser/page_extension_parser.dart';
import '../../domain/parser/page_recognition.dart';
import '../../domain/parser/page_rules.dart';
import '../../domain/parser/payment_method.dart';
import '../../domain/parser/payment_method_recognizers.dart';
import '../../domain/parser/payment_page.dart';
import '../../domain/parser/sms.dart';
import '../../domain/parser/wechat_transfer.dart';
import '../../domain/parser/wechat_transfer_notify.dart';
import '../../ports/billing_watcher.dart';

/// 每个采集来源的解析函数。按来源绑定解析器，避免在 use case 里按 kind 分支。
CsvParseResult parseNotifyEvent(CapturedEvent event) {
  if (event.kind == CaptureKind.wechatNotify) {
    final observation = parseWechatTransferNotify(
      event.payload,
      recordedAt: event.occurredAt,
    );
    if (observation != null) {
      return CsvParseResult(wechatTransfer: observation);
    }
  }
  return parseNotify(event.kind, event.payload, recordedAt: event.occurredAt);
}

CsvParseResult parseSmsEvent(CapturedEvent event) =>
    parseBankSms(event.payload, recordedAt: event.occurredAt);

/// 用户切换付款方式时产生的独立事件：只解析观察，不生成流水。
CsvParseResult parsePaymentMethodEvent(CapturedEvent event) {
  if (event.kind != CaptureKind.paymentMethod) {
    return CsvParseResult(
      issues: [
        ParseIssue(
          rowIndex: 0,
          field: '来源',
          message: '不支持的来源 ${event.kind.name}',
        ),
      ],
    );
  }

  final observation = recognizePaymentMethod(
    PaymentMethodEvent(
      packageName: event.meta['package'] ?? '',
      activity: event.meta['activity'] ?? '',
      lines: [
        for (final line in event.payload.split('\n'))
          if (line.trim().isNotEmpty) line.trim(),
      ],
      occurredAt: event.occurredAt,
    ),
    recognizers: defaultPaymentMethodRecognizers,
  );
  if (observation == null) return const CsvParseResult();
  return CsvParseResult(paymentMethod: observation);
}

String? _nonEmpty(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// iOS 适配层没有包名与 Activity，只能送来源提示（快捷指令填的）或
/// 前台 App（记录应用活动）。这里统一归一成和 Android 等价的包名，
/// 之后渠道、默认账户、平台标签都走同一张 [pageSources] 表。
String? pageSourceHintOf(CapturedEvent event) =>
    _nonEmpty(event.meta['sourceHint']) ??
    _nonEmpty(event.meta['activityHint']);

String resolvedPagePackage(CapturedEvent event, {String? hint}) {
  final rawPackage = event.meta['package'] ?? '';
  if (pageSourceOf(rawPackage) != null) return rawPackage;
  final hinted = pageSourceFromHint(hint ?? pageSourceHintOf(event));
  return hinted?.packageName ?? rawPackage;
}

/// 页面来源：Kotlin 只把可见文字按行放进 payload，包名与页面信息在 meta 里。
/// 先按载入的适配文件解析；没有扩展命中时退回通用解析器。
CsvParseResult parsePaymentPageEvent(
  CapturedEvent event, {
  List<PageExtension> extensions = const [],
  List<PageExtension> disabledExtensions = const [],
  bool packageTreeDisabled = false,
}) {
  if (event.kind == CaptureKind.paymentMethod) {
    return parsePaymentMethodEvent(event);
  }
  if (event.kind != CaptureKind.wechatPage &&
      event.kind != CaptureKind.alipayPage &&
      event.kind != CaptureKind.page) {
    return CsvParseResult(
      issues: [
        ParseIssue(
          rowIndex: 0,
          field: '来源',
          message: '不支持的来源 ${event.kind.name}',
        ),
      ],
    );
  }

  final hidden = event.meta['hidden'];
  final manual = event.meta['manual'] == 'true';
  final lines = event.payload.split('\n');
  // 用户主动提交的截图（Android 分享、iOS 分享扩展与快捷指令）没有前台包名：
  // 先用它自带的来源线索，没有线索再按渠道词推断，都推不出才退回手动截图来源。
  final sourceHint =
      pageSourceHintOf(event) ?? (manual ? channelHintOfLines(lines) : null);
  final packageName = resolvedPagePackage(event, hint: sourceHint);
  final pageSource = pageSourceOf(packageName) ?? pageSourceFromHint(sourceHint);
  final hintPlatform = event.meta['paymentMethodPlatform'];
  final hintMethod = event.meta['paymentMethodHint'];
  final page = PaymentPageText(
    packageName: packageName,
    activity: event.meta['activity'] ?? '',
    // OCR 误字在进入解析前统一归一（己/已、商戶、储蓋卡），
    // 否则标签匹配不上会退到位置兜底，把页头文字当成对方。
    // 分享进来的截图和页面采集用同一个中文 OCR，误字一样，所以按渠道而不是按包名判断。
    lines: event.meta['ocr'] == 'true' &&
            (packageName == 'com.tencent.mm' || pageSource?.channel == 'wechat')
        ? [for (final line in lines) normalizeWechatOcr(line)]
        : lines,
    hiddenLines: hidden == null || hidden.isEmpty
        ? const []
        : [
            for (final line in hidden.split('\n'))
              if (line.trim().isNotEmpty) line,
          ],
    visitId: event.meta['visitId'],
    orderId: event.meta['orderId'],
    pageKind: PageKind.fromName(event.meta['pageKind']),
    enrichment: event.meta['enrichment'] == 'true',
    paymentMethodHint: hintMethod == null || hintPlatform == null
        ? null
        : PaymentMethodObservation(
            platform: PaymentMethodPlatform.values.byName(hintPlatform),
            method: hintMethod,
            occurredAt: event.occurredAt,
            packageName: packageName,
            activity: event.meta['activity'] ?? '',
          ),
    sourceHint: sourceHint,
    manualRecognition: manual,
  );
  // 手动输入没有应用上下文：不猜扩展来源，也不走微信专用状态机；
  // 通用解析器先读出金额、时间、单号和对方，来源只作为渠道配置。
  if (manual) return parsePaymentPage(page, recordedAt: event.occurredAt);
  // 取消页优先于转账状态机与扩展解析：它不生成流水，只清空
  // 收银台上当前识别的账户。
  final cancel = paymentCancelResult(page);
  if (cancel != null) return cancel;
  // 转账组被停用时不能再跑状态机，否则页面关了仍会生成待确认转账。
  final transferDisabled = disabledExtensions.any(
    (extension) => wechatTransferPageIds.contains(extension.id),
  );
  final transfer = transferDisabled
      ? const NotWechatTransfer()
      : parseWechatTransferPage(page, recordedAt: event.occurredAt);
  switch (transfer) {
    case WechatTransferSkip():
      return const CsvParseResult();
    case WechatTransferIncome(:final draft):
      return CsvParseResult(drafts: [draft]);
    case WechatTransferIssue(:final field, :final message):
      return CsvParseResult(
        issues: [ParseIssue(rowIndex: 0, field: field, message: message)],
      );
    case WechatTransferObserve(:final observation):
      return CsvParseResult(wechatTransfer: observation);
    case NotWechatTransfer():
      final matched = parseWithPageExtension(
        page,
        extensions,
        recordedAt: event.occurredAt,
      );
      if (matched != null) return matched;
      // 启用的规则都没命中，但这一页属于被停用的规则：不记账。
      if (disabledExtensions.any(
        (extension) => extensionMatchesPage(extension, page, page.lines),
      )) {
        return const CsvParseResult();
      }
      if (packageTreeDisabled) return const CsvParseResult();
      return parsePaymentPage(page, recordedAt: event.occurredAt);
  }
}

final class LegacyCaptureRecognizer implements CaptureRecognizer {
  LegacyCaptureRecognizer({
    required this.id,
    required int Function() version,
    required this.kinds,
    required this.parse,
  }) : _version = version;

  @override
  final String id;
  final int Function() _version;

  @override
  int get version => _version();

  final Set<CaptureKind> kinds;
  final CsvParseResult Function(CapturedEvent event) parse;

  @override
  bool supports(CapturedEvent event) => kinds.contains(event.kind);

  @override
  Future<RecognitionResult> recognize(RecognitionRequest request) async =>
      parse(request.event);
}
