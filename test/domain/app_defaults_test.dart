import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/app_defaults.dart';
import 'package:flowledger/domain/parser/page_extension.dart';

void main() {
  test('内置页面规则提供应用、包名与内置默认账户', () {
    final entries = appDefaultEntries(const []);
    final wechat = entries.firstWhere((entry) => entry.key == 'wechat');

    expect(wechat.label, '微信支付');
    expect(wechat.builtinAccount, '零钱');
    expect(wechat.packages, contains('com.tencent.mm'));
  });

  test('页面适配文件声明的包与渠道并入应用列表', () {
    final extension = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "example.pay",
  "name": "示例收银台",
  "priority": 100,
  "match": {"package": "com.example.pay"},
  "successWords": ["支付成功"],
  "account": {"default": "示例余额"},
  "output": {"channel": "example"}
}
''');

    final entries = appDefaultEntries([extension]);
    final example = entries.firstWhere((entry) => entry.key == 'example');

    expect(example.label, '示例收银台');
    expect(example.builtinAccount, '示例余额');
    expect(example.packages, contains('com.example.pay'));
  });
}
