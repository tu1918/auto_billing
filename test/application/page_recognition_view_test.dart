import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/views/page_recognition.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/page_recognition.dart';

PageExtensionEntry _entry(String file, {bool enabled = true}) {
  final extension = PageExtension.fromJsonString(
    File('assets/pages/$file').readAsStringSync(),
  );
  return PageExtensionEntry(
    source: file,
    origin: PageExtensionOrigin.builtin,
    label: extension.name,
    text: '',
    enabled: enabled,
    active: enabled,
    extension: extension,
    packageName: extension.match.packageName,
    method: pageMethodOf(extension),
  );
}

void main() {
  test('VR-01 微信转账进截图识别，微信的包内其他页面进页面文字', () {
    final view = buildPageRecognition(
      entries: [_entry('wechat_transfer_in.json')],
      disabledTree: const {},
      disabledOcr: const {},
    );
    final wechatTree = view.tree.apps.singleWhere(
      (app) => app.packageName == 'com.tencent.mm',
    );
    expect(wechatTree.label, '微信支付');
    expect(wechatTree.pages.single.label, '其他页面');
    expect(view.ocr.apps.single.packageName, 'com.tencent.mm');
    expect(view.ocr.apps.single.pages.single.label, '微信转账');
    expect(view.ocr.apps.single.pages.single.key, wechatTransferGroupKey);
  });

  test('VR-01b 微信转账收款与付款合并成同一行', () {
    final view = buildPageRecognition(
      entries: [
        _entry('wechat_transfer_in.json'),
        _entry('wechat_transfer_out.json'),
      ],
      disabledTree: const {},
      disabledOcr: const {},
    );
    final wechat = view.ocr.apps.single;
    expect(wechat.pages, hasLength(1));
    expect(wechat.pages.single.key, wechatTransferGroupKey);
    expect(wechat.pages.single.label, '微信转账');
  });

  test('VR-02 整包放行应用只有一个「其他页面」并可停用', () {
    final view = buildPageRecognition(
      entries: const [],
      disabledTree: {packagePageKey('com.sankuai.meituan')},
      disabledOcr: const {},
    );
    final meituan = view.tree.apps.singleWhere(
      (app) => app.packageName == 'com.sankuai.meituan',
    );
    expect(meituan.label, '美团');
    expect(meituan.pages.single.label, '其他页面');
    expect(meituan.pages.single.enabled, isFalse);
    expect(meituan.pages.single.status, '已停用');
  });

  test('VR-03 导入文件的应用名与错误条目', () {
    final extension = PageExtension.fromJsonString('''
{
  "schema": 1,
  "id": "demo.app",
  "name": "示例页",
  "appName": "示例应用",
  "priority": 100,
  "match": { "package": "com.example.pay", "activityContains": ["ResultActivity"] },
  "successWords": ["支付成功"],
  "account": { "default": "示例余额" }
}
''');
    final view = buildPageRecognition(
      entries: [
        PageExtensionEntry(
          source: '/tmp/demo.app.json',
          origin: PageExtensionOrigin.imported,
          label: extension.name,
          text: '',
          enabled: true,
          active: true,
          extension: extension,
          packageName: extension.match.packageName,
          method: pageMethodOf(extension),
        ),
        const PageExtensionEntry(
          source: '/tmp/broken.json',
          origin: PageExtensionOrigin.imported,
          label: '导入的适配文件 2',
          text: '{}',
          enabled: false,
          error: '不是有效的 JSON',
        ),
      ],
      disabledTree: const {},
      disabledOcr: const {},
    );
    final app = view.tree.apps.singleWhere(
      (app) => app.packageName == 'com.example.pay',
    );
    expect(app.label, '示例应用');
    expect(app.pages.single.label, '示例页');
    expect(
      view.tree.apps.any((app) => app.label == '导入的适配文件 2'),
      isFalse,
    );
  });

  test('VR-04 应用批量状态按页面计算', () {
    final view = buildPageRecognition(
      entries: [
        _entry('alipay_transfer.json'),
        _entry('alipay_withdraw.json', enabled: false),
      ],
      disabledTree: const {'alipay.withdraw'},
      disabledOcr: const {},
    );
    final alipay = view.tree.apps.singleWhere(
      (app) => app.packageName == 'com.eg.android.AlipayGphone',
    );
    // 其他页面 + 传入的两条页面（测试只给两条内置规则）
    expect(alipay.pages, hasLength(3));
    expect(alipay.enabledCount, 2);
    expect(alipay.allEnabled, isFalse);
  });
}
