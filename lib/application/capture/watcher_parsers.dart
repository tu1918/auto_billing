import '../../domain/model/draft.dart';
import '../../domain/model/page_text.dart';
import '../../domain/parser/csv_result.dart';
import '../../domain/parser/notify.dart';
import '../../domain/parser/page_extension.dart';
import '../../domain/parser/page_extension_parser.dart';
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

/// 页面来源：Kotlin 只把可见文字按行放进 payload，包名与页面信息在 meta 里。
/// 先按载入的适配文件解析；没有扩展命中时退回通用解析器。
CsvParseResult parsePaymentPageEvent(
  CapturedEvent event, {
  List<PageExtension> extensions = const [],
}) {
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
  final packageName = event.meta['package'] ?? '';
  final lines = event.payload.split('\n');
  final page = PaymentPageText(
    packageName: packageName,
    activity: event.meta['activity'] ?? '',
    // OCR 误字在进入解析前统一归一（己/已、商戶、储蓋卡），
    // 否则标签匹配不上会退到位置兜底，把页头文字当成对方。
    lines: event.meta['ocr'] == 'true' && packageName == 'com.tencent.mm'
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
  );
  final transfer = parseWechatTransferPage(page, recordedAt: event.occurredAt);
  return switch (transfer) {
    WechatTransferSkip() => const CsvParseResult(),
    WechatTransferIncome(:final draft) => CsvParseResult(drafts: [draft]),
    WechatTransferIssue(:final field, :final message) => CsvParseResult(
      issues: [ParseIssue(rowIndex: 0, field: field, message: message)],
    ),
    WechatTransferObserve(:final observation) => CsvParseResult(
      wechatTransfer: observation,
    ),
    NotWechatTransfer() =>
      parseWithPageExtension(page, extensions, recordedAt: event.occurredAt) ??
          parsePaymentPage(page, recordedAt: event.occurredAt),
  };
}
