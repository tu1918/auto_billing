import 'dart:convert';
import 'dart:io';

/// 造一份最小 PDF：一个 Identity-H 字体，每页一个内容流。
/// 与抖音导出的 FPDF 结构一致（BT x y Td (utf16be) Tj ET）。
List<int> buildPdf(
  List<List<(double, double, String)>> pages, {
  bool compress = false,
}) {
  final objects = <String>[];
  final pageCount = pages.length;
  final firstPage = 4;
  final firstContent = firstPage + pageCount;

  objects.add('<< /Type /Catalog /Pages 2 0 R >>');
  objects.add(
    '<< /Type /Pages /Kids [${[for (var i = 0; i < pageCount; i++) '${firstPage + i} 0 R'].join(' ')}] /Count $pageCount >>',
  );
  objects.add(
    '<< /Type /Font /Subtype /Type0 /BaseFont /Test /Encoding /Identity-H >>',
  );

  for (var i = 0; i < pageCount; i++) {
    objects.add(
      '<< /Type /Page /Parent 2 0 R '
      '/Resources << /Font << /F1 3 0 R >> >> '
      '/Contents ${firstContent + i} 0 R >>',
    );
  }

  for (var i = 0; i < pageCount; i++) {
    final content = StringBuffer('BT /F1 10 Tf ET\n');
    for (final (x, y, text) in pages[i]) {
      content.write('BT $x $y Td (${_pdfString(text)})Tj ET\n');
    }
    final raw = latin1.encode(content.toString());
    final data = compress ? ZLibEncoder().convert(raw) : raw;
    objects.add(
      '<< /Length ${data.length} '
      '${compress ? '/Filter /FlateDecode ' : ''}>>\nstream\n'
      '${latin1.decode(data)}\nendstream',
    );
  }

  final buffer = StringBuffer('%PDF-1.7\n');
  for (var i = 0; i < objects.length; i++) {
    buffer.write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  buffer.write('trailer\n<< /Root 1 0 R >>\n%%EOF\n');
  return latin1.encode(buffer.toString());
}

String _pdfString(String text) {
  final bytes = <int>[];
  for (final unit in text.codeUnits) {
    bytes.add((unit >> 8) & 0xFF);
    bytes.add(unit & 0xFF);
  }
  return [
    for (final byte in bytes)
      if (byte == 0x28 || byte == 0x29 || byte == 0x5C)
        '\\${String.fromCharCode(byte)}'
      else
        String.fromCharCode(byte),
  ].join();
}

/// 与真实抖音账单同样的表头与列位置，附带一条换行单元格。
List<(double, double, String)> douyinTablePage() => [
  (54, 500, '交易时间'),
  (127, 500, '收/支/其他'),
  (193, 500, '金额（元）'),
  (277, 500, '收/付款方式'),
  (424, 500, '交易单号'),
  (576, 500, '交易对方'),
  (713, 500, '商家单号'),
  (32, 480, '2026-11-07 09:51:06'),
  (146, 480, '支出'),
  (210, 480, '29.90'),
  (266, 480, '工商银行借记卡（5'),
  (370, 480, '2105012611070505646301514658'),
  (570, 480, '上海拉扎斯信息科技'),
  (670, 480, '200106(1)'),
  (296, 470, '590）'),
  (726, 470, '8477'),
];
