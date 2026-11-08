import '../../core/money.dart';
import '../model/draft.dart';
import 'csv_result.dart';

const pouchParserVersion = 1;

const _required = ['订单号', '交易时间', '交易说明', '交易金额'];

final _pouchName = RegExp(r'支付宝小荷包名称\s*[:：]\s*(.+)$');

String? _pouchNameOf(List<String> lines) {
  for (final line in lines) {
    final match = _pouchName.firstMatch(line.trim());
    if (match != null) {
      final name = match.group(1)!.trim();
      if (name.isNotEmpty) return name;
    }
  }
  return null;
}

/// 小荷包自己导出的「余额收支明细」：带说明文字和一行独立表头，
/// 金额列用正负号表示进出，转入/转出/还款是账户间挪动。
CsvParseResult parsePouchCsv(String text) {
  final lines = text.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'));

  final name = _pouchNameOf(lines);
  if (name == null) {
    throw const ParseFormatException('未找到小荷包名称', ['支付宝小荷包名称']);
  }

  var headerIndex = -1;
  var columns = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.startsWith('订单号') && line.contains('交易时间')) {
      headerIndex = i;
      columns = splitCsvLine(line);
      break;
    }
  }

  if (headerIndex < 0) {
    throw ParseFormatException('未找到小荷包收支明细表头', List.of(_required));
  }

  final missing = _required.where((column) => !columns.contains(column)).toList();
  if (missing.isNotEmpty) {
    throw ParseFormatException(
      '小荷包收支明细列名与预期不符',
      missing,
      actualColumns: columns,
    );
  }

  int indexOf(String column) => columns.indexOf(column);

  final orderAt = indexOf('订单号');
  final timeAt = indexOf('交易时间');
  final descriptionAt = indexOf('交易说明');
  final amountAt = indexOf('交易金额');
  final accountHint = '支付宝小荷包($name)';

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

    final amountText = fields[amountAt].replaceFirst(RegExp(r'^\+'), '');
    final amount = Money.tryParse(amountText);
    if (amount == null) {
      issues.add(
        ParseIssue(
          rowIndex: rowNumber,
          field: '交易金额',
          message: '无法解析金额「${fields[amountAt]}」',
        ),
      );
      continue;
    }
    if (amount.cents == 0) continue;

    final occurredAt = DateTime.tryParse(fields[timeAt].trim());
    if (occurredAt == null) {
      issues.add(
        ParseIssue(
          rowIndex: rowNumber,
          field: '交易时间',
          message: '无法解析时间「${fields[timeAt]}」',
        ),
      );
      continue;
    }

    final description = fields[descriptionAt].trim();
    final orderId = fields[orderAt].trim();
    drafts.add(
      TxnDraft(
        accountHint: accountHint,
        occurredAt: occurredAt,
        amountCents: amount.cents.abs(),
        direction: amount.cents >= 0 ? Direction.inflow : Direction.outflow,
        counterparty: '',
        description: description,
        externalId: orderId.isEmpty ? null : orderId,
        status: TxnStatus.ok,
        flowHint: _flowHintOf(description),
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

FlowHint _flowHintOf(String description) {
  if (description.contains('转入') ||
      description.contains('转出') ||
      description.contains('还款')) {
    return FlowHint.transfer;
  }
  return FlowHint.none;
}
