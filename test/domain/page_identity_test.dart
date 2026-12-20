import 'dart:io';

import 'package:flowledger/domain/model/page_text.dart';
import 'package:flowledger/domain/parser/page_extension.dart';
import 'package:flowledger/domain/parser/page_identity.dart';
import 'package:flutter_test/flutter_test.dart';

List<PageExtension> _builtins() => [
  for (final file in Directory('assets/pages').listSync().whereType<File>())
    PageExtension.fromJsonString(file.readAsStringSync()),
];

PaymentPageText _ocr(List<String> lines) => PaymentPageText(
  packageName: 'ios.manual',
  activity: 'ios.share',
  lines: lines,
  manualRecognition: true,
);

String _identifiedId(PaymentPageText page) {
  final result = resolvePageIdentity(page, _builtins());
  return switch (result) {
    PageIdentityIdentified(:final extension) => extension.id,
    PageIdentityAmbiguous(:final pageIds) => 'ambiguous:${pageIds.join(',')}',
    PageIdentityIncomplete(:final message) => 'incomplete:$message',
    PageIdentityUnknown() => 'unknown',
  };
}

void main() {
  test('I-01 OCR 表征把十类真实页面分别映射到唯一页面类型', () {
    final cases = <String, List<String>>{
      'alipay.bill_detail': [
        '账单详情',
        '支出15元',
        '交易成功',
        '支付时间',
        '2026-11-09 12:06:14',
        '付款方式',
        '花呗',
        '商品说明',
        '公共服务平台餐厅',
        '收款方全称',
        '某餐厅',
        '账单分类',
        '餐饮美食',
      ],
      'alipay.cashier': [
        '¥9.80',
        '懒猫社长中海国际店',
        '¥9.80',
        '付款方式',
        '工商银行储蓄卡（5590）',
        '支金豆+100',
        '支付有礼',
      ],
      'alipay.transfer': [
        '账单详情',
        '5元',
        '转账成功',
        '收款方式',
        '账户余额',
        '转账备注',
        '淘宝评价奖励',
        '计入收支',
      ],
      'alipay.withdraw': [
        '40元',
        '交易成功',
        '提现到',
        '中国工商银行（5590）',
        '处理进度',
        '提现说明',
        '实时提现',
      ],
      'douyin.bill_detail': [
        '商品订单',
        '支付成功',
        '支付时间 2026-11-09 17:38:42',
        '支付方式 抖音月付',
        '商户单号 1116729012703738062',
        '交易单号 2001022611090706723122969474',
      ],
      'wechat.wallet_bill_detail': [
        '交易详情',
        '-8.00',
        '美团',
        '当前状态',
        '支付成功',
        '支付时间 2026年11月17日 08:12:30',
        '商品 早餐',
        '商户全称 某某早餐店',
        '收单机构 财付通',
        '交易单号 4500000515202611171234567890',
      ],
      'wechat.appbrand_bill_detail': [
        '小程序',
        '交易详情',
        '服务',
        '-79.00',
        '美团',
        '当前状态 支付成功',
        '商品 Meituan-毛茸茸·宠动园',
        '商户全称 南京市江宁区宠宠宠物店',
        '收单机构 北京钱袋宝支付技术有限公司',
        '交易服务',
      ],
      'wechat.luckymoney_in': ['方晶的红包', '恭喜发财,大吉大利', '1.00', '已存入零钱,可直接转账'],
      'wechat.transfer_in': [
        '你已收款，资金已存入零钱',
        '1.00',
        '零钱余额',
        '转账时间',
        '2026年11月14日 09:47:46',
        '收款时间',
        '2026年11月14日 09:47:54',
      ],
      'wechat.transfer_out': [
        '转账给 方晶',
        '1.00',
        '零钱',
        '转账时间',
        '2026年11月14日 10:05:21',
      ],
    };

    for (final entry in cases.entries) {
      expect(
        _identifiedId(_ocr(entry.value)),
        entry.key,
        reason: '${entry.key} 应只命中自己的页面表征',
      );
    }
  });

  test('I-02 不同页面同时命中时报告冲突，不按 priority 选择', () {
    final base = _builtins()
        .firstWhere((item) => item.id == 'alipay.cashier')
        .toJson();
    PageExtension conflicting(String id) {
      final json = <String, Object?>{
        ...base,
        'id': id,
        'identity': [
          {'regex': '冲突页面', 'meaning': '测试冲突'},
        ],
      };
      return PageExtension.fromJson(json);
    }

    final result = resolvePageIdentity(_ocr(const ['冲突页面']), [
      conflicting('demo.a'),
      conflicting('demo.b'),
    ]);

    expect(result, isA<PageIdentityAmbiguous>());
    expect((result as PageIdentityAmbiguous).pageIds.toSet(), {
      'demo.a',
      'demo.b',
    });
  });

  test('I-03 没有页面表征证据时保持未知，交给通用解析器兜底', () {
    final result = resolvePageIdentity(
      _ocr(const ['支付成功', '¥12.00', '付款方式', '零钱']),
      _builtins(),
    );

    expect(result, isA<PageIdentityUnknown>());
  });

  test('I-03b 已有明确来源时，不用其它应用的页面表征', () {
    final result = resolvePageIdentity(
      const PaymentPageText(
        packageName: 'ios.wechat',
        activity: '',
        lines: [
          '¥9.80',
          '懒猫社长中海国际店',
          '¥9.80',
          '付款方式',
          '工商银行储蓄卡（5590）',
          '支金豆+100',
          '支付有礼',
        ],
        manualRecognition: true,
      ),
      _builtins(),
    );

    expect(result, isA<PageIdentityUnknown>());
  });

  test('I-04 identity 非法格式在导入期整份拒绝', () {
    final base = _builtins().first.toJson();
    expect(
      () => PageExtension.fromJson({
        ...base,
        'identity': [
          {'regex': '(', 'meaning': '无效正则'},
        ],
      }),
      throwsA(isA<PageExtensionError>()),
    );
    expect(
      () => PageExtension.fromJson({
        ...base,
        'identity': [
          {'regex': '有效', 'meaning': ''},
        ],
      }),
      throwsA(isA<PageExtensionError>()),
    );
  });
}
