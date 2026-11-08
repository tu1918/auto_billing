import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/import_from_mailbox.dart';
import 'package:flowledger/application/usecases/mail_settings.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/infra/mail/memory_bill_inbox.dart';
import 'package:flowledger/infra/mail/zip_bill_unpacker.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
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

({ImportPage page, MemorySecureStore store}) buildPage({FakeMailbox? mailbox}) {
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
  );
  return (
    page: ImportPage(settings: settings, importer: importer, now: () => t0),
    store: store,
  );
}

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
    expect(find.text('输入解压码'), findsOneWidget);

    await tester.tap(find.text('输入解压码'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '解析'));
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
}
