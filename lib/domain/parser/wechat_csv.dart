import '../../core/money.dart';
import '../model/draft.dart';
import 'csv_result.dart';

const parserVersion = 1;

const _required = [
  '交易时间',
  '交易类型',
  '交易对方',
  '商品',
  '收/支',
  '金额(元)',
  '支付方式',
  '当前状态',
  '交易单号',
];

CsvParseResult parseWechatCsv(String text) {
  final lines = text
      .replaceFirst('\uFEFF', '')
      .split(RegExp(r'\r?\n'));

  var headerIndex = -1;
  var columns = <String>[];
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].startsWith('交易时间') && lines[i].contains('交易类型')) {
      headerIndex = i;
      columns = splitCsvLine(lines[i]);
      break;
    }
  }

  if (headerIndex < 0) {
    throw ParseFormatException('未找到微信账单表头', List.of(_required));
  }

  final missing = _required.where((name) => !columns.contains(name)).toList();
  if (missing.isNotEmpty) {
    throw ParseFormatException('微信账单列名与预期不符', missing, actualColumns: columns);
  }

  int indexOf(String name) => columns.indexOf(name);

  final timeAt = indexOf('交易时间');
  final partyAt = indexOf('交易对方');
  final goodsAt = indexOf('商品');
  final directionAt = indexOf('收/支');
  final amountAt = indexOf('金额(元)');
  final payAt = indexOf('支付方式');
  final statusAt = indexOf('当前状态');
  final orderAt = indexOf('交易单号');

  final drafts = <TxnDraft>[];
  final issues = <ParseIssue>[];

  for (var i = headerIndex + 1; i < lines.length; i++) {
    final line = lines[i].trim();
    if (isFooterLine(line)) continue;
    final rowNumber = i + 1;
    final fields = splitCsvLine(line);
    if (fields.length < columns.length) {
      issues.add(ParseIssue(
        rowIndex: rowNumber,
        field: '行',
        message: '列数不足',
      ));
      continue;
    }

    final amount = Money.tryParse(fields[amountAt]);
    if (amount == null) {
      issues.add(ParseIssue(
        rowIndex: rowNumber,
        field: '金额(元)',
        message: '无法解析金额「${fields[amountAt]}」',
      ));
      continue;
    }

    final direction = switch (fields[directionAt]) {
      '收入' => Direction.inflow,
      '支出' => Direction.outflow,
      _ => null,
    };
    if (direction == null) {
      issues.add(ParseIssue(
        rowIndex: rowNumber,
        field: '收/支',
        message: '未知的收支方向「${fields[directionAt]}」',
      ));
      continue;
    }

    final occurredAt = DateTime.tryParse(fields[timeAt]);
    if (occurredAt == null) {
      issues.add(ParseIssue(
        rowIndex: rowNumber,
        field: '交易时间',
        message: '无法解析时间「${fields[timeAt]}」',
      ));
      continue;
    }

    final statusText = fields[statusAt];
    final status = statusText.contains('退款')
        ? TxnStatus.refunded
        : statusText.contains('关闭') || statusText.contains('撤销')
            ? TxnStatus.closed
            : TxnStatus.ok;

    final orderId = fields[orderAt];

    drafts.add(
      TxnDraft(
        accountHint: fields[payAt].isEmpty ? '微信零钱' : fields[payAt],
        occurredAt: occurredAt,
        amountCents: amount.cents,
        direction: direction,
        counterparty: fields[partyAt],
        description: fields[goodsAt],
        externalId: orderId.isEmpty ? null : orderId,
        status: status,
        flowHint: FlowHint.none,
        rowIndex: rowNumber,
      ),
    );
  }

  return CsvParseResult(
    drafts: drafts,
    issues: issues,
    headerColumns: columns,
  );
}
