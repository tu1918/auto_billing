import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/page_recognition.dart';

PageExtension _page(String id) => PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "$id",
  "name": "$id",
  "priority": 100,
  "match": { "package": "com.example.pay" },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');

PageExtension _builtin(String file) =>
    PageExtension.fromJsonString(File('assets/pages/$file').readAsStringSync());

void main() {
  test('PR-01 内置页面按实际识别方式归档', () {
    expect(pageMethodOf(_builtin('alipay_transfer.json')), PageMethod.tree);
    expect(pageMethodOf(_builtin('douyin_bill_detail.json')), PageMethod.tree);
    expect(pageMethodOf(_builtin('wechat_transfer_in.json')), PageMethod.ocr);
    expect(pageMethodOf(_builtin('wechat_luckymoney_in.json')), PageMethod.ocr);
    expect(
      pageMethodOf(_builtin('wechat_appbrand_bill_detail.json')),
      PageMethod.ocr,
    );
  });

  test('PR-02 微信转账两页共用一个键', () {
    expect(
      pageKeyOf(_builtin('wechat_transfer_in.json')),
      wechatTransferGroupKey,
    );
    expect(
      pageKeyOf(_builtin('wechat_transfer_out.json')),
      wechatTransferGroupKey,
    );
    expect(pageKeyOf(_builtin('alipay_transfer.json')), 'alipay.transfer');
    expect(pageLabelOf(_builtin('wechat_transfer_out.json')), '微信转账');
    expect(pageLabelOf(_builtin('alipay_transfer.json')), '支付宝转账成功页');
  });

  test('PR-03 应用名优先内置来源，其次 appName，最后包名', () {
    expect(appLabelOf(_builtin('alipay_transfer.json')), '支付宝');
    expect(appLabelOf(_page('demo.unknown')), 'com.example.pay');
    final named = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.named",
  "name": "示例页",
  "appName": "示例应用",
  "priority": 100,
  "match": { "package": "com.example.pay" },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
    expect(appLabelOf(named), '示例应用');
    expect(packagePageKey('com.example.pay'), '@package:com.example.pay');
  });

  test('PR-04 停用页匹配同时看 OCR Activity 与页面文字', () {
    final page = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.ocr",
  "name": "示例 OCR 页",
  "priority": 100,
  "match": {
    "package": "com.example.pay",
    "ocrActivityContains": ["BlankTreeActivity"],
    "anyLineContains": ["支付成功"]
  },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
    const text = PaymentPageText(
      packageName: 'com.example.pay',
      activity: 'com.example.pay.BlankTreeActivity',
      lines: ['支付成功', '¥ 12.00'],
    );
    expect(extensionMatchesPage(page, text, text.lines), isTrue);

    const other = PaymentPageText(
      packageName: 'com.example.pay',
      activity: 'com.example.pay.OtherActivity',
      lines: ['支付成功', '¥ 12.00'],
    );
    expect(extensionMatchesPage(page, other, other.lines), isFalse);
  });
}
