import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/infra/pdf/pdf_table_text.dart';

import '../fixtures/synthetic_pdf.dart';

void main() {
  test('PDF-01 按表头列对齐，换行单元格落在原列', () {
    final text = extractPdfTableText(buildPdf([douyinTablePage()]));

    expect(text.split('\n'), [
      '交易时间\t收/支/其他\t金额（元）\t收/付款方式\t交易单号\t交易对方\t商家单号',
      '2026-11-07 09:51:06\t支出\t29.90\t工商银行借记卡（5\t'
          '2105012611070505646301514658\t上海拉扎斯信息科技\t200106(1)',
      '\t\t\t590）\t\t\t8477',
    ]);
  });

  test('PDF-02 FlateDecode 压缩的内容流与未压缩结果一致', () {
    final plain = extractPdfTableText(buildPdf([douyinTablePage()]));
    final packed = extractPdfTableText(
      buildPdf([douyinTablePage()], compress: true),
    );

    expect(packed, plain);
  });

  test('PDF-03 没有表头的页面（签名页）不产出表格行', () {
    final text = extractPdfTableText(
      buildPdf([
        douyinTablePage(),
        [(655, 355, '抖音支付科技有限公司'), (410, 24, '5/5')],
      ]),
    );

    expect(text, isNot(contains('科技有限公司')));
    expect(text, isNot(contains('5/5')));
  });
}
