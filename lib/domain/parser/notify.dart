import '../../core/money.dart';
import '../model/draft.dart';
import 'csv_result.dart';

const notifyParserVersion = 1;

final _yenAmount = RegExp(r'¥\s*([0-9,]+(?:\.[0-9]{1,2})?)');
final _yuanAmount = RegExp(r'([0-9,]+(?:\.[0-9]{1,2})?)\s*元');
final _payMethod = RegExp(r'(?:支付方式|付款方式|支付账户)\s*[:：]?\s*(\S+)');
final _peer = RegExp(r'(?:收款方|付款方|对方|商户)\s*[:：]?\s*(\S+)');

const _inflowWords = ['收款到账', '收款成功', '到账', '退款', '收入'];
const _outflowWords = ['付款', '支付成功', '已支付', '消费', '扣款'];

String? _amountText(String text) {
  final yen = _yenAmount.firstMatch(text);
  if (yen != null) return yen.group(1);
  final yuan = _yuanAmount.firstMatch(text);
  return yuan?.group(1);
}

CsvParseResult parseNotify(
  CaptureKind kind,
  String payload, {
  required DateTime recordedAt,
}) {
  if (kind != CaptureKind.wechatNotify && kind != CaptureKind.alipayNotify) {
    return CsvParseResult(
      issues: [
        ParseIssue(rowIndex: 0, field: '来源', message: '不支持的来源 ${kind.name}'),
      ],
    );
  }

  final text = payload.replaceAll(RegExp(r'\s+'), ' ').trim();
  final amountText = _amountText(text);
  final amount = amountText == null ? null : Money.tryParse(amountText);

  if (amount == null) {
    return CsvParseResult(
      issues: [
        ParseIssue(rowIndex: 0, field: '金额', message: '未识别的通知文本「$text」'),
      ],
    );
  }

  final actionText = text.replaceAll(_peer, '');
  final isInflow = _inflowWords.any(actionText.contains);
  final isOutflow = _outflowWords.any(actionText.contains);
  if (!isInflow && !isOutflow) {
    return CsvParseResult(
      issues: [
        ParseIssue(rowIndex: 0, field: '收/支', message: '未识别的通知文本「$text」'),
      ],
    );
  }

  final direction = isInflow && !isOutflow
      ? Direction.inflow
      : Direction.outflow;

  final method = _payMethod.firstMatch(text)?.group(1);
  final peer = _peer.firstMatch(text)?.group(1);

  return CsvParseResult(
    drafts: [
      TxnDraft(
        accountHint:
            method ?? (kind == CaptureKind.wechatNotify ? '微信零钱' : '支付宝余额'),
        occurredAt: recordedAt,
        amountCents: amount.abs().cents,
        direction: direction,
        counterparty: peer ?? '',
        description: kind == CaptureKind.wechatNotify ? '微信支付通知' : '支付宝通知',
        externalId: null,
        status: TxnStatus.ok,
        flowHint: FlowHint.none,
        rowIndex: 0,
        // 通知不带时间，只有采集时刻；对方字段有原文时才算显式。
        timeExplicit: false,
        counterpartyExplicit: peer != null,
        layer: PaymentLayer.payment,
        channel: kind == CaptureKind.wechatNotify ? 'wechat' : 'alipay',
      ),
    ],
  );
}
