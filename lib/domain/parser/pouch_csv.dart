import '../../core/money.dart';
import '../model/draft.dart';
import 'csv_result.dart';

const pouchParserVersion = 2;

const _required = ['订单号', '交易时间', '交易说明'];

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

/// 小荷包自己导出的「余额收支明细」：带说明文字和一行独立表头。
/// 旧版用带正负号的「交易金额」，新版拆成「收入金额 / 支出金额」两列，
/// 两种都要支持。转入/转出/还款是账户间挪动。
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

  int indexOf(String column) => columns.indexOf(column);

  final signedAmount = columns.contains('交易金额');
  final splitAmount = columns.contains('收入金额') && columns.contains('支出金额');
  if (!signedAmount && !splitAmount) {
    throw ParseFormatException('小荷包收支明细列名与预期不符', const [
      '交易金额',
      '收入金额',
      '支出金额',
    ], actualColumns: columns);
  }

  final baseMissing = _required
      .where((column) => !columns.contains(column))
      .toList();
  if (baseMissing.isNotEmpty) {
    throw ParseFormatException(
      '小荷包收支明细列名与预期不符',
      baseMissing,
      actualColumns: columns,
    );
  }

  final orderAt = indexOf('订单号');
  final timeAt = indexOf('交易时间');
  final descriptionAt = indexOf('交易说明');
  final amountAt = signedAmount ? indexOf('交易金额') : -1;
  final incomeAt = signedAmount ? -1 : indexOf('收入金额');
  final expenseAt = signedAmount ? -1 : indexOf('支出金额');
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

    final int cents;
    if (signedAmount) {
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
      cents = amount.cents;
    } else {
      final incomeText = fields[incomeAt].trim();
      final expenseText = fields[expenseAt].trim();
      final income = incomeText.isEmpty ? null : Money.tryParse(incomeText);
      final expense = expenseText.isEmpty ? null : Money.tryParse(expenseText);
      if ((incomeText.isNotEmpty && income == null) ||
          (expenseText.isNotEmpty && expense == null)) {
        issues.add(
          ParseIssue(
            rowIndex: rowNumber,
            field: '收入金额/支出金额',
            message: '无法解析金额「$incomeText / $expenseText」',
          ),
        );
        continue;
      }
      cents = (income?.cents ?? 0) - (expense?.cents ?? 0);
    }
    if (cents == 0) continue;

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
        amountCents: cents.abs(),
        direction: cents >= 0 ? Direction.inflow : Direction.outflow,
        counterparty: '',
        description: description,
        externalId: orderId.isEmpty ? null : orderId,
        status: TxnStatus.ok,
        flowHint: _flowHintOf(description),
        rowIndex: rowNumber,
        timeExplicit: true,
        // 小荷包明细没有对方字段。
        counterpartyExplicit: false,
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

FlowHint _flowHintOf(String description) {
  if (description.contains('转入') ||
      description.contains('转出') ||
      description.contains('还款')) {
    return FlowHint.transfer;
  }
  return FlowHint.none;
}
