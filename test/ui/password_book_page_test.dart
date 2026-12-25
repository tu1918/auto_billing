import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/bill_passwords.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/ports/bill_password_store.dart';
import 'package:flowledger/ui/pages/password_book_page.dart';

final t0 = DateTime(2026, 11, 15, 20);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class MemoryBillPasswordStore implements BillPasswordStore {
  BillPasswordBook book = BillPasswordBook.empty();

  @override
  Future<BillPasswordBook> load() async => book;

  @override
  Future<void> save(BillPasswordBook next) async => book = next;
}

BillPasswords passwordsWith(BillPasswordBook book) => BillPasswords(
  store: MemoryBillPasswordStore()..book = book,
  clock: FixedClock(),
  initial: book,
);

Widget host(BillPasswords passwords) => MaterialApp(
  home: PasswordBookPage(passwords: passwords),
);

void main() {
  testWidgets('按应用分组显示解压码、申请时间与已使用', (tester) async {
    final passwords = passwordsWith(
      BillPasswordBook.empty()
          .withCodes(
            BillPasswordPlatform.wechat,
            ['035826'],
            at: t0,
            requestedAt: DateTime(2026, 11, 8, 16, 48),
          )
          .withCodes(BillPasswordPlatform.alipay, ['778899'], at: t0)
          .withBinding('wechat:b.zip:1', '035826'),
    );

    await tester.pumpWidget(host(passwords));
    await tester.pumpAndSettle();

    expect(find.text('微信'), findsOneWidget);
    expect(find.text('支付宝'), findsOneWidget);
    expect(find.text('035826'), findsOneWidget);
    expect(find.text('778899'), findsOneWidget);
    expect(find.text('申请时间 2026-11-08 16:48'), findsOneWidget);
    expect(find.text('已使用'), findsOneWidget);
  });

  testWidgets('没有记录时给出提示', (tester) async {
    await tester.pumpWidget(host(passwordsWith(BillPasswordBook.empty())));
    await tester.pumpAndSettle();

    expect(find.text('这里保存识别过的账单解压码'), findsOneWidget);
  });

  testWidgets('修改一个码，列表与绑定都跟着变', (tester) async {
    final book = BillPasswordBook.empty()
        .withCodes(BillPasswordPlatform.wechat, ['035826'], at: t0)
        .withBinding('wechat:b.zip:1', '035826');
    final passwords = passwordsWith(book);

    await tester.pumpWidget(host(passwords));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('修改'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '035827');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('035827'), findsOneWidget);
    expect(find.text('035826'), findsNothing);
    expect(passwords.book.boundCode('wechat:b.zip:1'), '035827');
  });

  testWidgets('删除一个码后从列表消失', (tester) async {
    final passwords = passwordsWith(
      BillPasswordBook.empty().withCodes(
        BillPasswordPlatform.alipay,
        ['778899'],
        at: t0,
      ),
    );

    await tester.pumpWidget(host(passwords));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(find.text('778899'), findsNothing);
    expect(passwords.book.passwords, isEmpty);
  });

  testWidgets('手动添加一个码', (tester) async {
    final passwords = passwordsWith(BillPasswordBook.empty());

    await tester.pumpWidget(host(passwords));
    await tester.pumpAndSettle();

    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '445566');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('445566'), findsOneWidget);
    expect(passwords.book.passwords.single.platform, BillPasswordPlatform.alipay);
  });
}
