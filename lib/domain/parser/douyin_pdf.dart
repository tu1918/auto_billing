import '../../core/money.dart';
import '../model/draft.dart';
import 'csv_result.dart';

const douyinParserVersion = 1;

const _required = ['交易时间', '收/支/其他', '金额（元）', '收/付款方式', '交易单号', '交易对方', '商家单号'];

/// 抖音支付导出的 PDF 流水：Infra 先把 PDF 文字按表头对齐成制表符分隔的表格，
/// 这里只负责把表格行映射成 `TxnDraft`。跨行拆开的单元格由后续行并回上一条记录。
CsvParseResult parseDouyinPdf(String text) {
  final lines = text.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'));

  var headerIndex = -1;
  var columns = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final cells = lines[i].split('\t').map((cell) => cell.trim()).toList();
    if (cells.contains('交易时间') && cells.contains('收/支/其他')) {
      headerIndex = i;
      columns = cells;
      break;
    }
  }

  if (headerIndex < 0) {
    throw ParseFormatException('未找到抖音交易流水表头', List.of(_required));
  }

  final missing = _required.where((name) => !columns.contains(name)).toList();
  if (missing.isNotEmpty) {
    throw ParseFormatException(
      '抖音交易流水列名与预期不符',
      missing,
      actualColumns: columns,
    );
  }

  int indexOf(String name) => columns.indexOf(name);

  final timeAt = indexOf('交易时间');
  final directionAt = indexOf('收/支/其他');
  final amountAt = indexOf('金额（元）');
  final payAt = indexOf('收/付款方式');
  final orderAt = indexOf('交易单号');
  final partyAt = indexOf('交易对方');

  final records = <_Record>[];
  final issues = <ParseIssue>[];

  for (var i = headerIndex + 1; i < lines.length; i++) {
    final line = lines[i].trimRight();
    if (line.trim().isEmpty) continue;
    final cells = line.split('\t');
    final rowNumber = i + 1;

    if (cells.first.trim().isEmpty) {
      // 页内换行：商家单号、支付方式或对方名称被拆到下一行，按列并回上一条记录。
      if (records.isEmpty) continue;
      final record = records.last;
      for (var c = 0; c < cells.length && c < record.fields.length; c++) {
        record.fields[c] += cells[c].trim();
      }
      continue;
    }

    final occurredAt = DateTime.tryParse(cells[timeAt].trim());
    // 每页重复的表头、页脚与说明文字没有时间列，直接跳过。
    if (occurredAt == null) continue;

    final fields = List<String>.from(cells);
    final amount = Money.tryParse(_field(fields, amountAt));
    if (amount == null) {
      issues.add(
        ParseIssue(
          rowIndex: rowNumber,
          field: '金额（元）',
          message: '无法解析金额「${_field(fields, amountAt)}」',
        ),
      );
      continue;
    }

    final directionText = _field(fields, directionAt);
    final neutral = directionText == '其他' || directionText == '不计收支';
    final direction = switch (directionText) {
      '收入' => Direction.inflow,
      '支出' || '其他' || '不计收支' => Direction.outflow,
      _ => null,
    };
    if (direction == null) {
      issues.add(
        ParseIssue(
          rowIndex: rowNumber,
          field: '收/支/其他',
          message: '未知的收支方向「$directionText」',
        ),
      );
      continue;
    }

    records.add(
      _Record(
        rowNumber: rowNumber,
        occurredAt: occurredAt,
        amountCents: amount.cents,
        direction: direction,
        neutral: neutral,
        fields: fields,
      ),
    );
  }

  final drafts = <TxnDraft>[];
  for (final record in records) {
    final pay = _field(record.fields, payAt);
    final party = _field(record.fields, partyAt);
    final orderId = _field(record.fields, orderAt);
    // 抖音的退款行只写「退款」，不写钱回到哪里；与美团/京东一致按中性转账记，
    // 避免把退款算成当月收入。
    final refund = pay.contains('退款');
    // 退款行只写「退款」，不写退回到哪里；先落到抖音余额，用户可再校准。
    final account = pay.isEmpty || pay == '退款' ? '抖音余额' : pay;
    drafts.add(
      TxnDraft(
        accountHint: account,
        occurredAt: record.occurredAt,
        amountCents: record.amountCents,
        direction: record.direction,
        counterparty: party,
        description: party,
        externalId: orderId.isEmpty ? null : orderId,
        status: refund ? TxnStatus.refunded : TxnStatus.ok,
        flowHint: record.neutral || refund ? FlowHint.transfer : FlowHint.none,
        rowIndex: record.rowNumber,
        timeExplicit: true,
        counterpartyExplicit: party.trim().isNotEmpty,
        accountInferred: pay.isEmpty || pay == '退款',
        channel: 'douyin',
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

String _field(List<String> fields, int index) =>
    index < fields.length ? fields[index].trim() : '';

final class _Record {
  _Record({
    required this.rowNumber,
    required this.occurredAt,
    required this.amountCents,
    required this.direction,
    required this.neutral,
    required this.fields,
  });

  final int rowNumber;
  final DateTime occurredAt;
  final int amountCents;
  final Direction direction;
  final bool neutral;

  /// 原始单元格，供后续换行把拆开的文字接回来。
  final List<String> fields;
}
