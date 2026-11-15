import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/domain/parser/bill_password_extract.dart';

final t0 = DateTime(2026, 11, 15, 10);

void main() {
  group('解压码提取', () {
    test('同一行的「解压密码：xxxxxx」', () {
      expect(extractBillPasswords(['解压密码：123456']), ['123456']);
    });

    test('标签和码被 OCR 拆成两行', () {
      expect(extractBillPasswords(['解压密码', '654321']), ['654321']);
    });

    test('夹在通知句子里的码', () {
      expect(
        extractBillPasswords(['你申请的账单明细文件发送成功，解压码 778899。']),
        ['778899'],
      );
    });

    test('字母数字混合的码', () {
      expect(extractBillPasswords(['解压密码：ab12cd']), ['ab12cd']);
    });

    test('订单号与金额不算解压码', () {
      expect(
        extractBillPasswords(['订单号 202611150000123456', '支付金额 123456.00']),
        isEmpty,
      );
    });

    test('同一页重复出现的码只留一条', () {
      expect(
        extractBillPasswords(['解压密码：123456', '解压密码：123456']),
        ['123456'],
      );
    });

    test('没有密码关键词的行不猜', () {
      expect(extractBillPasswords(['微信支付', '交易单号 4200001234']), isEmpty);
    });
  });

  group('密码本', () {
    test('同一个码再读到只更新时间，不重复入桶', () {
      final book = BillPasswordBook.empty()
          .withCodes(
            BillPasswordPlatform.alipay,
            ['123456'],
            at: t0,
          )
          .withCodes(
            BillPasswordPlatform.alipay,
            ['123456'],
            at: t0.add(const Duration(hours: 2)),
          );

      expect(book.codesFor(BillPasswordPlatform.alipay), ['123456']);
      expect(book.passwords.single.capturedAt, t0.add(const Duration(hours: 2)));
    });

    test('每个平台各自一个桶，最新的排在前面', () {
      final book = BillPasswordBook.empty()
          .withCodes(BillPasswordPlatform.alipay, ['111111'], at: t0)
          .withCodes(BillPasswordPlatform.wechat, ['222222'], at: t0)
          .withCodes(
            BillPasswordPlatform.alipay,
            ['333333'],
            at: t0.add(const Duration(minutes: 5)),
          );

      expect(book.codesFor(BillPasswordPlatform.alipay), ['333333', '111111']);
      expect(book.codesFor(BillPasswordPlatform.wechat), ['222222']);
    });

    test('超出上限淘汰最旧的码', () {
      var book = BillPasswordBook.empty(maxPerPlatform: 2);
      for (var i = 0; i < 4; i++) {
        book = book.withCodes(
          BillPasswordPlatform.alipay,
          ['00000$i'],
          at: t0.add(Duration(minutes: i)),
        );
      }

      expect(book.codesFor(BillPasswordPlatform.alipay), ['000003', '000002']);
    });

    test('用过的码记在压缩包上，换包不影响', () {
      final book = BillPasswordBook.empty().withBinding('alipay:a.zip:100', '123456');

      expect(book.boundCode('alipay:a.zip:100'), '123456');
      expect(book.boundCode('alipay:b.zip:100'), isNull);
    });

    test('同一个压缩包重新绑定会覆盖旧的码', () {
      final book = BillPasswordBook.empty()
          .withBinding('alipay:a.zip:100', '123456')
          .withBinding('alipay:a.zip:100', '654321');

      expect(book.boundCode('alipay:a.zip:100'), '654321');
      expect(book.bindings.length, 1);
    });

    test('JSON 往返保留码、平台、时间与绑定', () {
      final book = BillPasswordBook.empty()
          .withCodes(BillPasswordPlatform.wechat, ['123456'], at: t0)
          .withBinding('wechat:b.zip:10', '123456');

      final restored = BillPasswordBook.fromJson(book.toJson());

      expect(restored.codesFor(BillPasswordPlatform.wechat), ['123456']);
      expect(restored.passwords.single.capturedAt, t0);
      expect(restored.boundCode('wechat:b.zip:10'), '123456');
    });

    test('JSON 损坏时按空密码本处理', () {
      final restored = BillPasswordBook.fromJson({'passwords': 'oops'});

      expect(restored.passwords, isEmpty);
      expect(restored.bindings, isEmpty);
    });
  });
}
