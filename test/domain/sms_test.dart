import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/parser/sms.dart';

void main() {
  test('S-01 支出短信带余额', () {
    final result = parseBankSms(
      '【招商银行】您账户1234于11月06日12:30向某某支付12.00元，余额1,234.56元。',
      recordedAt: DateTime(2026, 11, 6, 12, 31),
    );
    final draft = result.drafts.single;
    expect(draft.amountCents, 1200);
    expect(draft.direction, Direction.outflow);
    expect(draft.accountHint, '招商银行储蓄卡(1234)');
    expect(draft.occurredAt, DateTime(2026, 11, 6, 12, 30));
    expect(result.balanceCents, 123456);
  });

  test('S-02 跨年：1 月收到 12 月 31 日的短信归上一年', () {
    final result = parseBankSms(
      '【招商银行】您账户1234于12月31日23:10消费8.00元，余额100.00元。',
      recordedAt: DateTime(2026, 1, 1, 0, 5),
    );
    expect(result.drafts.single.occurredAt, DateTime(2025, 12, 31, 23, 10));
  });

  test('S-03 收入短信', () {
    final result = parseBankSms(
      '【工商银行】您尾号5678的账户于11月06日09:00收入工资5,000.00元，余额9,000.00元。',
      recordedAt: DateTime(2026, 11, 6, 9, 1),
    );
    final draft = result.drafts.single;
    expect(draft.direction, Direction.inflow);
    expect(draft.amountCents, 500000);
    expect(draft.accountHint, '工商银行储蓄卡(5678)');
    expect(result.balanceCents, 900000);
  });

  test('S-04 非银行短信不解析', () {
    final result = parseBankSms(
      '【验证码】您的验证码是 123456',
      recordedAt: DateTime(2026, 11, 6),
    );
    expect(result.drafts, isEmpty);
  });

  test('S-05 同一年内不误退一年', () {
    final result = parseBankSms(
      '【招商银行】您账户1234于11月06日12:30支付12.00元，余额100.00元。',
      recordedAt: DateTime(2026, 11, 6, 12, 31),
    );
    expect(result.drafts.single.occurredAt.year, 2026);
  });
}
