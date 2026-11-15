import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/bill_passwords.dart';
import 'package:flowledger/application/usecases/import_from_mailbox.dart';
import 'package:flowledger/application/usecases/mail_settings.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/infra/mail/memory_bill_inbox.dart';
import 'package:flowledger/infra/mail/zip_bill_unpacker.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ports/bill_password_store.dart';
import 'package:flowledger/ports/mailbox.dart';
import 'package:flowledger/ports/secure_store.dart';
import 'package:flowledger/ui/pages/import_page.dart';

final t0 = DateTime(2026, 11, 5, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

final class MemorySecureStore implements SecureStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

final class FakeMailbox implements MailboxSource {
  FakeMailbox({this.attachments = const [], this.verifyError});

  final List<MailAttachment> attachments;
  final MailFailure? verifyError;

  @override
  Future<void> verify(MailboxAccount account) async {
    final error = verifyError;
    if (error != null) throw error;
  }

  @override
  Future<MailboxScan> fetchBillAttachments({
    required MailboxAccount account,
    required DateTime since,
  }) async => MailboxScan(
    attachments: attachments,
    mailboxCount: 1,
    messageCount: attachments.length,
  );
}

final class MemoryBillPasswordStore implements BillPasswordStore {
  BillPasswordBook book = BillPasswordBook.empty();

  @override
  Future<BillPasswordBook> load() async => book;

  @override
  Future<void> save(BillPasswordBook next) async => book = next;
}

({ImportPage page, MemorySecureStore store}) buildPage({
  FakeMailbox? mailbox,
  BillPasswords? passwords,
}) {
  final store = MemorySecureStore();
  final settings = MailSettingsUseCase(store: store);
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'test',
  );
  final importer = ImportFromMailboxUseCase(
    mailbox: mailbox ?? FakeMailbox(),
    unpacker: const ZipBillUnpacker(),
    inbox: MemoryBillInbox(),
    session: session,
    decode: decodeCsvBytes,
    passwords: passwords,
  );
  return (
    page: ImportPage(settings: settings, importer: importer, now: () => t0),
    store: store,
  );
}

MailAttachment encryptedZip() => MailAttachment(
  messageId: 'm2',
  subject: '微信支付账单',
  receivedAt: t0,
  fileName: '微信支付账单(20261001-20261031).zip',
  bytes: File('test/fixtures/bill_encrypted.zip').readAsBytesSync(),
);

BillPasswords knownPasswords() => BillPasswords(
  store: MemoryBillPasswordStore(),
  clock: FixedClock(),
  initial: BillPasswordBook.empty().withCodes(
    BillPasswordPlatform.wechat,
    ['123456'],
    at: t0,
  ),
);

MailAttachment wechatCsv() => MailAttachment(
  messageId: 'm1',
  subject: '微信支付账单',
  receivedAt: t0,
  fileName: '微信支付账单(20261001-20261031).csv',
  bytes: File('test/fixtures/wechat_sample.csv').readAsBytesSync(),
);

void main() {
  testWidgets('首次进入显示邮箱表单，保存后可以获取账单', (tester) async {
    final built = buildPage();

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    expect(find.text('邮箱配置'), findsOneWidget);
    expect(find.text('测试连接并保存'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), 'me@qq.com');
    await tester.enterText(find.byType(TextField).at(1), 'auth-code');
    await tester.tap(find.text('测试连接并保存'));
    await tester.pumpAndSettle();

    expect(find.text('me@qq.com'), findsOneWidget);
    expect(find.text('获取账单'), findsOneWidget);

    await tester.tap(find.text('获取账单'));
    await tester.pumpAndSettle();

    expect(find.textContaining('没有找到最近'), findsOneWidget);
  });

  testWidgets('获取账单后逐份解析，解析过的文件保留且不重复获取', (tester) async {
    final built = buildPage(mailbox: FakeMailbox(attachments: [wechatCsv()]));
    built.store.values[mailSettingsKey] = jsonEncode(
      const MailSettings(
        account: MailboxAccount(
          providerId: 'qq',
          host: 'imap.qq.com',
          username: 'me@qq.com',
          password: 'auth-code',
        ),
      ).toJson(),
    );

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    await tester.tap(find.text('获取账单'));
    await tester.pumpAndSettle();

    expect(find.text('微信支付账单(20261001-20261031).csv'), findsOneWidget);
    expect(find.text('微信 · 刚刚\n待解析'), findsOneWidget);
    expect(find.text('解析'), findsOneWidget);

    await tester.tap(find.text('解析'));
    await tester.pumpAndSettle();

    expect(find.textContaining('已解析 · 新增 4 笔'), findsOneWidget);

    await tester.tap(find.text('获取账单'));
    await tester.pumpAndSettle();

    expect(find.textContaining('这次没有新账单'), findsOneWidget);
    expect(find.text('微信支付账单(20261001-20261031).csv'), findsOneWidget);
  });

  testWidgets('已保存的配置直接显示账户与获取按钮', (tester) async {
    final built = buildPage();
    built.store.values[mailSettingsKey] = jsonEncode(
      const MailSettings(
        account: MailboxAccount(
          providerId: 'qq',
          host: 'imap.qq.com',
          username: 'me@qq.com',
          password: 'auth-code',
        ),
        rangeDays: 30,
      ).toJson(),
    );

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    expect(find.text('me@qq.com'), findsOneWidget);
    expect(find.textContaining('最近 30 天'), findsOneWidget);
    expect(find.text('获取账单'), findsOneWidget);
    expect(find.text('测试连接并保存'), findsNothing);
  });

  testWidgets('登录失败时把原因放在界面上', (tester) async {
    final built = buildPage(
      mailbox: FakeMailbox(
        verifyError: const MailFailure(
          MailFailureKind.authentication,
          '邮箱登录失败：请确认邮箱地址与授权码',
        ),
      ),
    );

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'me@qq.com');
    await tester.enterText(find.byType(TextField).at(1), 'wrong');
    await tester.tap(find.text('测试连接并保存'));
    await tester.pumpAndSettle();

    expect(find.textContaining('邮箱登录失败'), findsOneWidget);
  });

  testWidgets('读到的解压码能命中时，不再要求用户输入', (tester) async {
    final built = buildPage(
      mailbox: FakeMailbox(attachments: [encryptedZip()]),
      passwords: knownPasswords(),
    );
    built.store.values[mailSettingsKey] = jsonEncode(
      const MailSettings(
        account: MailboxAccount(
          providerId: 'qq',
          host: 'imap.qq.com',
          username: 'me@qq.com',
          password: 'auth-code',
        ),
      ).toJson(),
    );

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();
    await tester.tap(find.text('获取账单'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('解析'));
    await tester.pumpAndSettle();

    expect(find.text('微信账单解压密码'), findsNothing);
    expect(find.textContaining('账单已解析'), findsOneWidget);
  });

  testWidgets('没有可用的码时仍然弹出输入框', (tester) async {
    final built = buildPage(mailbox: FakeMailbox(attachments: [encryptedZip()]));
    built.store.values[mailSettingsKey] = jsonEncode(
      const MailSettings(
        account: MailboxAccount(
          providerId: 'qq',
          host: 'imap.qq.com',
          username: 'me@qq.com',
          password: 'auth-code',
        ),
      ).toJson(),
    );

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();
    await tester.tap(find.text('获取账单'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('解析'));
    await tester.pumpAndSettle();

    expect(find.text('微信账单解压密码'), findsOneWidget);
  });
}
