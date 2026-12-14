import '../model/draft.dart';
import '../model/payment_method.dart';
import '../recognition/recognition_result.dart';
import 'wechat_transfer.dart';

final class CsvParseResult implements RecognitionResult {
  const CsvParseResult({
    this.drafts = const [],
    this.issues = const [],
    this.headerColumns = const [],
    this.balanceCents,
    this.verified = false,
    this.wechatTransfer,
    this.paymentMethod,
    this.paymentOutcome,
  });

  @override
  final List<TxnDraft> drafts;
  @override
  final List<ParseIssue> issues;
  final List<String> headerColumns;

  /// 只有银行短信带余额。
  @override
  final int? balanceCents;

  /// 列名是否已与真实导出样本核对过。M1 全部为 false。
  final bool verified;

  /// 微信转账页/通知观察到的生命周期状态。非空时由应用层写成证据 op。
  @override
  final WechatTransferObservation? wechatTransfer;

  /// 用户切换付款方式时观察到的账户；只补证据，不直接生成流水。
  @override
  final PaymentMethodObservation? paymentMethod;

  /// 一次支付尝试的结果；成功时消费已识别的账户，取消时清空。
  @override
  final PaymentOutcomeObservation? paymentOutcome;
}

final class ParseFormatException implements Exception {
  const ParseFormatException(
    this.message,
    this.missingColumns, {
    this.actualColumns = const [],
  });

  final String message;
  final List<String> missingColumns;

  /// 文件里实际切出来的表头，用来诊断「到底漂移成了什么样」。
  final List<String> actualColumns;

  @override
  String toString() =>
      'ParseFormatException: $message（缺失列：${missingColumns.join('、')}）';
}

/// 账单尾部的分隔线与导出信息不是数据行。
bool isFooterLine(String line) {
  final text = line.trim();
  if (text.isEmpty) return true;
  if (RegExp(r'^-{3,}').hasMatch(text)) return true;
  if (text.startsWith('导出时间')) return true;
  return false;
}

/// 账单 CSV 的字段可能含逗号，按双引号规则切分。
List<String> splitCsvLine(String line) {
  final fields = <String>[];
  final buffer = StringBuffer();
  var quoted = false;
  for (var i = 0; i < line.length; i++) {
    final char = line[i];
    if (char == '"') {
      if (quoted && i + 1 < line.length && line[i + 1] == '"') {
        buffer.write('"');
        i++;
      } else {
        quoted = !quoted;
      }
    } else if (char == ',' && !quoted) {
      fields.add(buffer.toString().trim());
      buffer.clear();
    } else {
      buffer.write(char);
    }
  }
  fields.add(buffer.toString().trim());
  return fields;
}
