import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/core/money.dart';

void main() {
  test('M-01 解析带货币符号与千分位', () {
    expect(Money.tryParse('¥1,234.56')!.cents, 123456);
  });

  test('M-02 解析不带货币符号的千分位', () {
    expect(Money.tryParse('1,234.56')!.cents, 123456);
  });

  test('M-03 负号', () {
    expect(Money.tryParse('-12.00')!.cents, -1200);
  });

  test('M-04 无小数位', () {
    expect(Money.tryParse('12')!.cents, 1200);
  });

  test('M-05 零值', () {
    expect(Money.tryParse('0.00')!.cents, 0);
  });

  test('M-06 非法输入一律返回 null', () {
    for (final raw in ['12.345', '1,23.4', '', '¥', 'abc', '１２.００']) {
      expect(Money.tryParse(raw), isNull, reason: raw);
    }
  });

  test('M-07 两位数以下补零', () {
    expect(const Money(5).toString(), '0.05');
  });

  test('M-08 整数金额', () {
    expect(const Money(123456).toString(), '1234.56');
  });

  test('M-09 负金额格式化', () {
    expect(const Money(-5).toString(), '-0.05');
  });

  test('M-10 自动补齐小数位', () {
    expect(const Money(10050).toString(), '100.50');
  });

  test('M-11 相加保留整数分', () {
    expect((const Money(1) + const Money(2)).cents, 3);
  });
}
