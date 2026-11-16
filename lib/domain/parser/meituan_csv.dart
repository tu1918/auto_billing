import '../../core/money.dart';
import '../model/draft.dart';
import 'csv_result.dart';

const meituanParserVersion = 1;

const _required = [
  '交易创建时间',
  '交易成功时间',
  '交易类型',
  '订单标题',
  '收/支',
  '支付方式',
  '订单金额',
  '实付金额',
  '交易单号',
];

/// 美团账单：订单金额是挂牌价，实付金额才是真正付出的钱；
/// 支付方式写的是「支付宝支付 / 微信支付 / 银行卡 / 美团月付」。
CsvParseResult parseMeituanCsv(String text) {
  final lines = text.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'));

  var headerIndex = -1;
  var columns = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.startsWith('交易创建时间') && line.contains('交易类型')) {
      headerIndex = i;
      columns = splitCsvLine(line);
      break;
    }
  }

  if (headerIndex < 0) {
    throw ParseFormatException('未找到美团账单表头', List.of(_required));
  }

  final missing = _required.where((name) => !columns.contains(name)).toList();
  if (missing.isNotEmpty) {
    throw ParseFormatException('美团账单列名与预期不符', missing, actualColumns: columns);
  }

  int indexOf(String name) => columns.indexOf(name);

  final createdTimeAt = indexOf('交易创建时间');
  final successTimeAt = indexOf('交易成功时间');
  final typeAt = indexOf('交易类型');
  final titleAt = indexOf('订单标题');
  final directionAt = indexOf('收/支');
  final payAt = indexOf('支付方式');
  final amountAt = indexOf('订单金额');
  final paidAt = indexOf('实付金额');
  final orderAt = indexOf('交易单号');

  final drafts = <TxnDraft>[];
  final issues = <ParseIssue>[];

  for (var i = headerIndex + 1; i < lines.length; i++) {
    final line = lines[i].trim();
    if (isFooterLine(line)) continue;
    final rowNumber = i + 1;
    final fields = splitCsvLine(line);
    if (fields.length < columns.length) {
      issues.add(ParseIssue(rowIndex: rowNumber, field: '行', message: '列数不足'));
      continue;
    }

    final paid = Money.tryParse(fields[paidAt]);
    final amount = paid ?? Money.tryParse(fields[amountAt]);
    if (amount == null) {
      issues.add(
        ParseIssue(
          rowIndex: rowNumber,
          field: '实付金额',
          message: '无法解析金额「${fields[paidAt]}」',
        ),
      );
      continue;
    }

    final created = DateTime.tryParse(fields[createdTimeAt].trim());
    final occurredAt =
        DateTime.tryParse(fields[successTimeAt].trim()) ?? created;
    if (occurredAt == null) {
      issues.add(
        ParseIssue(
          rowIndex: rowNumber,
          field: '交易创建时间',
          message: '无法解析时间「${fields[createdTimeAt]}」',
        ),
      );
      continue;
    }

    final directionText = fields[directionAt].trim();
    final neutral = directionText == '不计收支';
    final direction = switch (directionText) {
      '收入' => Direction.inflow,
      '支出' || '不计收支' => Direction.outflow,
      _ => null,
    };
    if (direction == null) {
      issues.add(
        ParseIssue(
          rowIndex: rowNumber,
          field: '收/支',
          message: '未知的收支方向「$directionText」',
        ),
      );
      continue;
    }

    final payText = fields[payAt];
    final title = fields[titleAt];
    final orderId = fields[orderAt];
    // 退款回到钱包是真实入账，但不是收入；与微信/支付宝账单的口径一致，
    // 记为中性转账，避免把退款算成当月收入。
    final refund = fields[typeAt].contains('退款');

    drafts.add(
      TxnDraft(
        accountHint: payText.isEmpty ? '美团余额' : payText,
        occurredAt: occurredAt,
        amountCents: amount.cents,
        direction: direction,
        counterparty: title,
        description: '',
        externalId: orderId.isEmpty ? null : orderId,
        status: TxnStatus.ok,
        flowHint: neutral || refund ? FlowHint.transfer : FlowHint.none,
        rowIndex: rowNumber,
        timeExplicit: true,
        counterpartyExplicit: title.trim().isNotEmpty,
        accountInferred: payText.isEmpty,
        layer: PaymentLayer.order,
        channel: 'meituan',
        matchTime: created ?? occurredAt,
        categoryHint: fields[typeAt].trim(),
      ),
    );
  }

  return CsvParseResult(
    drafts: drafts,
    issues: issues,
    headerColumns: columns,
    verified: true,
  );
}
