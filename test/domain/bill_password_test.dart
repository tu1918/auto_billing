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

  group('申请时间提取', () {
    test('从「申请时间 2026年11月8日 16:48:11」取到时间', () {
      expect(
        extractRequestedAt(['账单流水文件发送成功', '申请时间 2026年11月8日 16:48:11']),
        DateTime(2026, 11, 8, 16, 48, 11),
      );
    });

    test('OCR 把「申请」读错也照样按日期取', () {
      expect(
        extractRequestedAt(['申诗时间 2026年11月8日16:48:11']),
        DateTime(2026, 11, 8, 16, 48, 11),
      );
    });

    test('支持横杠与斜杠日期', () {
      expect(
        extractRequestedAt(['申请时间 2026-11-08 16:48']),
        DateTime(2026, 11, 8, 16, 48),
      );
      expect(
        extractRequestedAt(['申请时间 2026/11/08 09:05']),
        DateTime(2026, 11, 8, 9, 5),
      );
    });

    test('多张卡片时取最上面那张的时间', () {
      expect(
        extractRequestedAt([
          '申请时间 2026年11月8日 16:48:11',
          '关闭时间 2026-11-08 19:40:21',
        ]),
        DateTime(2026, 11, 8, 16, 48, 11),
      );
    });

    test('没有日期时返回 null', () {
      expect(extractRequestedAt(['解压密码 035826']), isNull);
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

    test('同一个码改名后绑定跟着改', () {
      final book = BillPasswordBook.empty()
          .withCodes(BillPasswordPlatform.wechat, ['123456'], at: t0)
          .withBinding('wechat:a.zip:1', '123456')
          .rename(BillPasswordPlatform.wechat, from: '123456', to: '654321');

      expect(book.codesFor(BillPasswordPlatform.wechat), ['654321']);
      expect(book.boundCode('wechat:a.zip:1'), '654321');
    });

    test('改名不会撞上已有的码', () {
      final book = BillPasswordBook.empty()
          .withCodes(BillPasswordPlatform.alipay, ['111111'], at: t0)
          .withCodes(BillPasswordPlatform.alipay, ['222222'], at: t0)
          .rename(BillPasswordPlatform.alipay, from: '111111', to: '222222');

      expect(book.codesFor(BillPasswordPlatform.alipay), ['222222']);
    });

    test('删除只影响该平台的桶，绑定保留', () {
      final book = BillPasswordBook.empty()
          .withCodes(BillPasswordPlatform.alipay, ['111111'], at: t0)
          .withCodes(BillPasswordPlatform.wechat, ['111111'], at: t0)
          .withBinding('alipay:a.zip:1', '111111')
          .remove(BillPasswordPlatform.alipay, '111111');

      expect(book.codesFor(BillPasswordPlatform.alipay), isEmpty);
      expect(book.codesFor(BillPasswordPlatform.wechat), ['111111']);
      expect(book.boundCode('alipay:a.zip:1'), '111111');
    });

    test('被绑定过的码算已使用', () {
      final book = BillPasswordBook.empty()
          .withCodes(BillPasswordPlatform.alipay, ['111111', '222222'], at: t0)
          .withBinding('alipay:a.zip:1', '111111');

      expect(book.isUsed('111111'), isTrue);
      expect(book.isUsed('222222'), isFalse);
    });

    test('申请时间单独保存，记录时间不受影响', () {
      final book = BillPasswordBook.empty().withCodes(
        BillPasswordPlatform.wechat,
        ['123456'],
        at: t0,
        requestedAt: t0.subtract(const Duration(days: 7)),
      );

      final item = book.passwords.single;
      expect(item.capturedAt, t0);
      expect(item.requestedAt, t0.subtract(const Duration(days: 7)));
    });

    test('JSON 往返保留码、平台、时间与绑定', () {
      final requestedAt = t0.subtract(const Duration(days: 3));
      final book = BillPasswordBook.empty()
          .withCodes(
            BillPasswordPlatform.wechat,
            ['123456'],
            at: t0,
            requestedAt: requestedAt,
          )
          .withBinding('wechat:b.zip:10', '123456');

      final restored = BillPasswordBook.fromJson(book.toJson());

      expect(restored.codesFor(BillPasswordPlatform.wechat), ['123456']);
      expect(restored.passwords.single.capturedAt, t0);
      expect(restored.passwords.single.requestedAt, requestedAt);
      expect(restored.boundCode('wechat:b.zip:10'), '123456');
    });

    test('JSON 损坏时按空密码本处理', () {
      final restored = BillPasswordBook.fromJson({'passwords': 'oops'});

      expect(restored.passwords, isEmpty);
      expect(restored.bindings, isEmpty);
    });
  });
}
