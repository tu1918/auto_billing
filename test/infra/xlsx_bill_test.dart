import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/registry.dart';
import 'package:flowledger/domain/rules/bill_source.dart';
import 'package:flowledger/infra/bill/xlsx_to_csv.dart';
import 'package:flowledger/infra/bill/zip_bill_unpacker.dart';
import 'package:flowledger/infra/text/text_decoder.dart';

const _ns = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';

List<int> buildXlsx() {
  final sharedStrings = [
    '微信支付账单明细',
    '交易时间',
    '交易类型',
    '交易对方',
    '商品',
    '收/支',
    '金额(元)',
    '支付方式',
    '当前状态',
    '交易单号',
    '商户单号',
    '备注',
    '商户消费',
    '测试商户',
    '测试商品',
    '支出',
    '零钱',
    '支付成功',
    'ORDER1',
    'MERCHANT1',
    '/',
  ];

  final sharedXml = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<sst xmlns="$_ns" count="${sharedStrings.length}" '
    'uniqueCount="${sharedStrings.length}">',
  );
  for (final value in sharedStrings) {
    sharedXml.write('<si><t>${_xml(value)}</t></si>');
  }
  sharedXml.write('</sst>');

  final row1 = '<row r="1"><c r="A1" t="s"><v>0</v></c></row>';
  final header = StringBuffer('<row r="2">');
  for (var i = 0; i < 11; i++) {
    final column = String.fromCharCode(65 + i);
    header.write('<c r="${column}2" t="s"><v>${i + 1}</v></c>');
  }
  header.write('</row>');

  final data = StringBuffer('<row r="3">')
    ..write('<c r="A3" s="1"><v>46332.5</v></c>')
    ..write('<c r="B3" t="s"><v>12</v></c>')
    ..write('<c r="C3" t="s"><v>13</v></c>')
    ..write('<c r="D3" t="s"><v>14</v></c>')
    ..write('<c r="E3" t="s"><v>15</v></c>')
    ..write('<c r="F3"><v>12.34</v></c>')
    ..write('<c r="G3" t="s"><v>16</v></c>')
    ..write('<c r="H3" t="s"><v>17</v></c>')
    ..write('<c r="I3" t="s"><v>18</v></c>')
    ..write('<c r="J3" t="s"><v>19</v></c>')
    ..write('<c r="K3" t="s"><v>20</v></c>')
    ..write('</row>');

  final sheetXml =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<worksheet xmlns="$_ns"><sheetData>'
      '$row1$header$data'
      '</sheetData></worksheet>';

  const stylesXml =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<styleSheet xmlns="$_ns">'
      '<numFmts count="1">'
      '<numFmt numFmtId="164" formatCode="yyyy-mm-dd hh:mm:ss"/>'
      '</numFmts>'
      '<cellXfs count="2">'
      '<xf numFmtId="0"/>'
      '<xf numFmtId="164" applyNumberFormat="1"/>'
      '</cellXfs>'
      '</styleSheet>';

  final archive = Archive()
    ..addFile(
      ArchiveFile.bytes(
        'xl/sharedStrings.xml',
        utf8.encode(sharedXml.toString()),
      ),
    )
    ..addFile(ArchiveFile.bytes('xl/styles.xml', utf8.encode(stylesXml)))
    ..addFile(
      ArchiveFile.bytes('xl/worksheets/sheet1.xml', utf8.encode(sheetXml)),
    );
  return ZipEncoder().encode(archive);
}

String _xml(String value) =>
    value.replaceAll('&', '&amp;').replaceAll('<', '&lt;');

List<int> buildPouchXlsx() {
  String cell(String ref, String value) =>
      '<c r="$ref" t="inlineStr"><is><t>${_xml(value)}</t></is></c>';

  final headers = [
    '订单号',
    '交易时间',
    '交易说明',
    '备注',
    '分摊人昵称',
    '分摊人姓名',
    '实际分摊金额',
    '交易操作人昵称',
    '交易操作人姓名',
    '交易金额',
  ];
  final headerCells = [
    for (var i = 0; i < headers.length; i++)
      cell('${String.fromCharCode(65 + i)}2', headers[i]),
  ].join();
  final dataCells = [
    cell('A3', 'O1'),
    cell('B3', '2026-11-07 13:31:44'),
    cell('C3', '转入'),
    cell('G3', '+450.00'),
    cell('J3', '+450.00'),
  ].join();

  final sheetXml =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<worksheet xmlns="$_ns"><sheetData>'
      '<row r="1">${cell('A1', '支付宝小荷包名称：还款')}</row>'
      '<row r="2">$headerCells</row>'
      '<row r="3">$dataCells</row>'
      '</sheetData></worksheet>';

  final archive = Archive()
    ..addFile(
      ArchiveFile.bytes('xl/worksheets/sheet1.xml', utf8.encode(sheetXml)),
    );
  return ZipEncoder().encode(archive);
}

void main() {
  test('XLSX 转 CSV：Excel 序列号日期与数字金额', () {
    final csv = XlsxToCsv.tryConvert(buildXlsx());

    expect(csv, isNotNull);
    expect(csv, contains('交易时间'));
    expect(csv, contains('2026-11-06 12:00:00'));
    expect(csv, contains('12.34'));
  });

  test('直接选择 XLSX 账单时先转 CSV，再交给微信解析器', () async {
    final xlsx = buildXlsx();
    final source = billSourceOfAttachment('微信支付账单(20260808-20261108).xlsx');
    expect(source, BillSource.wechatCsv);

    final bills = await const ZipBillUnpacker().unpack(
      xlsx,
      fileName: '微信支付账单(20260808-20261108).xlsx',
    );
    expect(bills, hasLength(1));
    final parsed = parseBill(source!, decodeCsvBytes(bills.single.bytes));
    expect(parsed.drafts.single.amountCents, 1234);
  });

  test('外层 ZIP 里的 XLSX 能解出并交给微信解析器', () async {
    final xlsx = buildXlsx();
    final outer = Archive()
      ..addFile(ArchiveFile.bytes('微信支付账单(20260808-20261108).xlsx', xlsx));
    final outerZip = ZipEncoder().encode(outer);

    final bills = await const ZipBillUnpacker().unpack(outerZip);

    expect(bills, hasLength(1));
    expect(bills.single.fileName, endsWith('.csv'));

    final parsed = parseBill(
      BillSource.wechatCsv,
      decodeCsvBytes(bills.single.bytes),
    );
    expect(parsed.issues, isEmpty);
    expect(parsed.drafts, hasLength(1));
    final draft = parsed.drafts.single;
    expect(draft.occurredAt, DateTime(2026, 11, 6, 12));
    expect(draft.amountCents, 1234);
    expect(draft.accountHint, '零钱');
    expect(draft.externalId, 'ORDER1');
  });

  test('外层 ZIP 里的小荷包 XLSX 解出后交给小荷包解析器', () async {
    final xlsx = buildPouchXlsx();
    final outer = Archive()
      ..addFile(ArchiveFile.bytes('支付宝小荷包余额收支明细.xlsx', xlsx));
    final outerZip = ZipEncoder().encode(outer);

    final bills = await const ZipBillUnpacker().unpack(outerZip);

    expect(bills, hasLength(1));
    expect(bills.single.fileName, endsWith('.csv'));

    final parsed = parseBill(
      BillSource.pouchCsv,
      decodeCsvBytes(bills.single.bytes),
    );
    expect(parsed.issues, isEmpty);
    final draft = parsed.drafts.single;
    expect(draft.accountHint, '支付宝小荷包(还款)');
    expect(draft.amountCents, 45000);
    expect(draft.direction, Direction.inflow);
    expect(draft.externalId, 'O1');
  });
}
