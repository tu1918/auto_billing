import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/infra/text/text_decoder.dart';

void main() {
  test('A-01 GBK 字节能被解码', () {
    final bytes = File('test/fixtures/alipay_gbk.csv').readAsBytesSync();
    final text = decodeCsvBytes(bytes);
    expect(text, contains('不计收支'));
    expect(text, contains('余额宝-单笔转入'));
  });

  test('A-05 UTF-8 字节同样能解码', () {
    final gbkBytes = File('test/fixtures/alipay_gbk.csv').readAsBytesSync();
    final text = decodeCsvBytes(gbkBytes);
    final utf8Bytes = utf8.encode(text);
    expect(decodeCsvBytes(utf8Bytes), text);
  });

  test('带 BOM 的 UTF-8 去掉 BOM', () {
    final bytes = [0xEF, 0xBB, 0xBF, ...utf8.encode('交易时间,金额')];
    expect(decodeCsvBytes(bytes).startsWith('交易时间'), isTrue);
  });
}
