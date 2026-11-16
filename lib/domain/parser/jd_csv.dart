import '../../core/money.dart';
import '../model/draft.dart';
import 'csv_result.dart';

const jdParserVersion = 1;

const _required = [
  '交易时间',
  '商户名称',
  '交易说明',
  '金额',
  '收/付款方式',
  '交易状态',
  '收/支',
  '交易订单号',
];

/// 京东「交易流水」：金额不带币种，导出字段尾部常带制表符；
/// 白条还款记为「不计收支」，需要拆成银行卡支出与白条入账两腿。
CsvParseResult parseJdCsv(String text) {
  final lines = text.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'));

  var headerIndex = -1;
  var columns = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.startsWith('交易时间') &&
        line.contains('商户名称') &&
        line.contains('交易说明')) {
      headerIndex = i;
      columns = splitCsvLine(line);
      break;
    }
  }

  if (headerIndex < 0) {
    throw ParseFormatException('未找到京东交易流水表头', List.of(_required));
  }

  final missing = _required.where((name) => !columns.contains(name)).toList();
  if (missing.isNotEmpty) {
    throw ParseFormatException(
      '京东交易流水列名与预期不符',
      missing,
      actualColumns: columns,
    );
  }

  int indexOf(String name) => columns.indexOf(name);

  final timeAt = indexOf('交易时间');
  final partyAt = indexOf('商户名称');
  final descriptionAt = indexOf('交易说明');
  final amountAt = indexOf('金额');
  final payAt = indexOf('收/付款方式');
  final statusAt = indexOf('交易状态');
  final directionAt = indexOf('收/支');
  final orderAt = indexOf('交易订单号');
  final categoryAt = indexOf('交易分类');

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

    final amount = Money.tryParse(fields[amountAt]);
    if (amount == null) {
      issues.add(
        ParseIssue(
          rowIndex: rowNumber,
          field: '金额',
          message: '无法解析金额「${fields[amountAt]}」',
        ),
      );
      continue;
    }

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

    final statusText = fields[statusAt];
    final counterparty = fields[partyAt];
    final description = fields[descriptionAt];
    final directionText = fields[directionAt].trim();
    final neutral = directionText == '不计收支';
    // 京东把「全额退款」也记成不计收支；钱是回到账户的，
    // 不能按支出方向记账，否则余额会反向变动。
    final refund = statusText.contains('退款') || description.contains('退款');
    final direction = switch (directionText) {
      '收入' => Direction.inflow,
      '支出' => Direction.outflow,
      '不计收支' => refund ? Direction.inflow : Direction.outflow,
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

    final status = refund
        ? TxnStatus.refunded
        : statusText.contains('关闭') ||
              statusText.contains('取消') ||
              statusText.contains('失败')
        ? TxnStatus.closed
        : TxnStatus.ok;

    final payText = fields[payAt];
    final pay = payText.isEmpty ? '京东余额' : payText;
    final payMissing = payText.isEmpty;
    final orderId = fields[orderAt];
    final categoryHint = categoryAt < 0 ? null : fields[categoryAt].trim();

    if (neutral && description.contains('还款') && !pay.contains('白条')) {
      drafts.add(
        TxnDraft(
          accountHint: pay,
          occurredAt: occurredAt,
          amountCents: amount.cents,
          direction: Direction.outflow,
          counterparty: counterparty,
          description: description,
          externalId: orderId.isEmpty ? null : orderId,
          status: status,
          flowHint: FlowHint.transfer,
          rowIndex: rowNumber,
          timeExplicit: true,
          counterpartyExplicit: counterparty.trim().isNotEmpty,
          accountInferred: payMissing,
          layer: PaymentLayer.order,
          channel: 'jd',
          categoryHint: categoryHint,
        ),
      );
      drafts.add(
        TxnDraft(
          accountHint: '京东白条',
          occurredAt: occurredAt,
          amountCents: amount.cents,
          direction: Direction.inflow,
          counterparty: counterparty,
          description: description,
          externalId: orderId.isEmpty ? null : orderId,
          status: status,
          flowHint: FlowHint.transfer,
          // 同一行的第二腿用不同 rowIndex，避免 txn id 相撞。
          rowIndex: rowNumber + 1000000,
          timeExplicit: true,
          counterpartyExplicit: counterparty.trim().isNotEmpty,
          accountInferred: false,
          layer: PaymentLayer.order,
          channel: 'jd',
          categoryHint: categoryHint,
        ),
      );
      continue;
    }

    drafts.add(
      TxnDraft(
        accountHint: pay,
        occurredAt: occurredAt,
        amountCents: amount.cents,
        direction: direction,
        counterparty: counterparty,
        description: description,
        externalId: orderId.isEmpty ? null : orderId,
        status: status,
        flowHint: neutral ? FlowHint.transfer : FlowHint.none,
        rowIndex: rowNumber,
        timeExplicit: true,
        counterpartyExplicit: counterparty.trim().isNotEmpty,
        accountInferred: payMissing,
        layer: PaymentLayer.order,
        channel: 'jd',
        categoryHint: categoryHint,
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
