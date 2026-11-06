import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/rules/mask.dart';

void main() {
  test('卡号只留后四位', () {
    expect(maskDigits('账号6222021234567890123'), '账号${'*' * 15}0123');
  });

  test('验证码整段打码，不保留后四位', () {
    expect(maskSecrets('验证码123456，5分钟内有效'), '验证码******，5分钟内有效');
  });

  test('按列遮蔽对方姓名与卡号，金额与时间保留', () {
    const header = [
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
    ];
    final masked = maskCsvLine(
      '2026-11-05 12:00:00,转账,张三,借款,收入,200.00,招商银行储蓄卡(6222021234567890123),已收款,4200001234567892,,',
      header,
    );
    expect(masked, contains('张*'));
    expect(masked, contains('200.00'));
    expect(masked, isNot(contains('6222021234567890123')));
    expect(masked, isNot(contains('4200001234567892')));
  });
}
