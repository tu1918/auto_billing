import '../../core/money.dart';
import '../model/draft.dart';
import 'alipay_payment_method.dart';
import 'csv_result.dart';

const _required = [
  '交易时间',
  '交易分类',
  '交易对方',
  '商品说明',
  '收/支',
  '金额',
  '收/付款方式',
  '交易状态',
  '交易订单号',
];

/// 支付宝会把「从别处出钱」的消费记成不计收支：小荷包付款在小荷包里
/// 还有一条支出，主账单只记资金变动。这些商户消费仍然要算支出，
/// 否则界面只剩一个没有正负号的中性金额。
const _transferCategories = {'投资理财', '信用借还', '账户存取', '转账红包', '退款'};

/// 分类缺失或含糊时，用说明里的动作词判断是不是内部流转。
const _transferWords = ['充值', '提现', '转入', '转出', '还款', '转账'];

FlowHint _flowHintOf(
  String description,
  String directionText,
  String category,
) {
  if (directionText == '不计收支') {
    if (_transferCategories.contains(category)) return FlowHint.transfer;
    if (_transferWords.any(description.contains)) return FlowHint.transfer;
    return FlowHint.none;
  }
  if (description.contains('收益') || description.contains('分红')) {
    return FlowHint.yieldIncome;
  }
  if (description.contains('申购') || description.contains('买入')) {
    return FlowHint.investmentOut;
  }
  if (description.contains('赎回') || description.contains('卖出')) {
    return FlowHint.investmentIn;
  }
  return FlowHint.none;
}

CsvParseResult parseAlipayCsv(String text) {
  final lines = text.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'));

  var headerIndex = -1;
  var columns = <String>[];
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].startsWith('交易时间') && lines[i].contains('交易分类')) {
      headerIndex = i;
      columns = splitCsvLine(lines[i]);
      break;
    }
  }

  if (headerIndex < 0) {
    throw ParseFormatException('未找到支付宝账单表头', List.of(_required));
  }

  final missing = _required.where((name) => !columns.contains(name)).toList();
  if (missing.isNotEmpty) {
    throw ParseFormatException('支付宝账单列名与预期不符', missing, actualColumns: columns);
  }

  int indexOf(String name) => columns.indexOf(name);

  final timeAt = indexOf('交易时间');
  final categoryAt = indexOf('交易分类');
  final partyAt = indexOf('交易对方');
  final goodsAt = indexOf('商品说明');
  final directionAt = indexOf('收/支');
  final amountAt = indexOf('金额');
  final payAt = indexOf('收/付款方式');
  final statusAt = indexOf('交易状态');
  final orderAt = indexOf('交易订单号');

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

    final statusText = fields[statusAt];
    final status = statusText.contains('退款')
        ? TxnStatus.refunded
        : statusText.contains('关闭') || statusText.contains('失败')
        ? TxnStatus.closed
        : TxnStatus.ok;

    final directionText = fields[directionAt];
    var direction = switch (directionText) {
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
    // 退款行是钱回到原账户，不是又花了一次；「不计收支」只是账单口径。
    if (status == TxnStatus.refunded && directionText == '不计收支') {
      direction = Direction.inflow;
    }

    final occurredAt = DateTime.tryParse(fields[timeAt]);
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

    final description = fields[goodsAt];
    final orderId = fields[orderAt];
    final payText = fields[payAt].trim();
    final funding = payText.isEmpty ? null : alipayFundingAccountOf(payText);

    drafts.add(
      TxnDraft(
        // 组合支付用 `&` 连接出资账户与优惠项，只有前者是账户。
        accountHint: funding ?? '支付宝余额',
        occurredAt: occurredAt,
        amountCents: amount.cents,
        direction: direction,
        counterparty: fields[partyAt],
        description: description,
        externalId: orderId.isEmpty ? null : orderId,
        status: status,
        flowHint: _flowHintOf(
          description,
          directionText,
          fields[categoryAt].trim(),
        ),
        rowIndex: rowNumber,
        timeExplicit: true,
        counterpartyExplicit: fields[partyAt].trim().isNotEmpty,
        accountInferred: funding == null,
        layer: PaymentLayer.payment,
        channel: 'alipay',
        categoryHint: fields[categoryAt].trim(),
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
