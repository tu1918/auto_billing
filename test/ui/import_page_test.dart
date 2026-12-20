import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/bill_archive.dart';
import 'package:flowledger/application/usecases/bill_passwords.dart';
import 'package:flowledger/application/usecases/import_from_mailbox.dart';
import 'package:flowledger/application/usecases/import_local_bills.dart';
import 'package:flowledger/application/usecases/mail_settings.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/infra/mail/memory_bill_inbox.dart';
import 'package:flowledger/infra/mail/zip_bill_unpacker.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/infra/store/file_bill_archive_store.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/domain/parser/registry.dart';
import 'package:flowledger/ports/bill_inbox.dart';
import 'package:flowledger/ports/bill_password_store.dart';
import 'package:flowledger/ports/device_bridge.dart';
import 'package:flowledger/ports/mailbox.dart';
import 'package:flowledger/ports/password_ball.dart';
import 'package:flowledger/ports/secure_store.dart';
import 'package:flowledger/ui/pages/import_page.dart';
import 'package:flowledger/ui/widgets/ledger_controls.dart';

import 'fake_device_bridge.dart';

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

  @override
  Future<void> deleteAll() async => values.clear();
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

final class FakePasswordBall implements PasswordBall {
  final List<bool> calls = [];
  bool enabled = true;
  bool supported = true;
  PasswordBallIssue? issue;

  @override
  Future<PasswordBallIssue?> setEnabled(bool enabled) async {
    this.enabled = enabled;
    calls.add(enabled);
    return enabled ? issue : null;
  }

  @override
  Future<bool?> isEnabled() async => enabled;

  @override
  Future<bool> isSupported() async => supported;
}

({
  ImportPage page,
  MemorySecureStore store,
  LedgerSession session,
  MemoryBillInbox inbox,
})
buildPage({
  FakeMailbox? mailbox,
  BillPasswords? passwords,
  UiPrefsUseCase? prefs,
  PasswordBall? passwordBall,
  BillArchive? archive,
  MemoryBillInbox? inbox,
  FakeDeviceBridge? device,
}) {
  final store = MemorySecureStore();
  final settings = MailSettingsUseCase(store: store);
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'test',
  );
  final billInbox = inbox ?? MemoryBillInbox();
  final importer = ImportFromMailboxUseCase(
    mailbox: mailbox ?? FakeMailbox(),
    unpacker: const ZipBillUnpacker(),
    inbox: billInbox,
    session: session,
    decode: decodeCsvBytes,
    passwords: passwords,
    archive: archive,
  );
  final localBills = device == null
      ? null
      : ImportLocalBillsUseCase(device: device, importer: importer);
  return (
    page: ImportPage(
      settings: settings,
      importer: importer,
      now: () => t0,
      prefs: prefs,
      passwordBall: passwordBall,
      archive: archive,
      localBills: localBills,
    ),
    store: store,
    session: session,
    inbox: billInbox,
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
  initial: BillPasswordBook.empty().withCodes(BillPasswordPlatform.wechat, [
    '123456',
  ], at: t0),
);

MailAttachment wechatCsv() => MailAttachment(
  messageId: 'm1',
  subject: '微信支付账单',
  receivedAt: t0,
  fileName: '微信支付账单(20261001-20261031).csv',
  bytes: File('test/fixtures/wechat_sample.csv').readAsBytesSync(),
);

void main() {
  testWidgets('从文件管理器选择本地账单后直接导入', (tester) async {
    final device = FakeDeviceBridge();
    final bytes = File('test/fixtures/wechat_sample.csv').readAsBytesSync();
    device.pickedBillFile = LocalBillFile(
      id: 'picked-1',
      fileName: '微信支付账单(20261001-20261031).csv',
      receivedAt: t0,
      bytes: Uint8List.fromList(bytes),
    );
    final built = buildPage(device: device);

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    expect(find.text('本地账单'), findsOneWidget);
    expect(find.text('从文件中选择'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('import-local-bill')));
    await tester.pumpAndSettle();

    expect(device.pickBillFileCount, 1);
    final bills = await built.inbox.list();
    expect(bills, hasLength(1));
    expect(bills.single.state, BillInboxState.parsed);
    expect(built.session.view.txnsOf(), isNotEmpty);
    expect(find.textContaining('导入 1 份'), findsOneWidget);
  });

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

  testWidgets('获取的新账单直接导入并归档', (tester) async {
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final built = buildPage(
      mailbox: FakeMailbox(attachments: [wechatCsv()]),
      archive: archive,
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

    // 不需要密码的 CSV 在获取时直接导入并归档。
    expect(archive.entries, hasLength(1));
    expect(find.text('解析'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('未处理的账单'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('未处理的账单'));
    await tester.pumpAndSettle();
    expect(find.text('全部已归档'), findsOneWidget);
    expect(find.textContaining('查看导入历史（1）'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('获取账单'),
      -240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('获取账单'));
    await tester.pumpAndSettle();

    expect(find.textContaining('这次没有新账单'), findsOneWidget);
    expect(archive.entries, hasLength(1));
    expect(find.textContaining('查看导入历史（1）'), findsOneWidget);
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
    // 旧配置的 30 天不在新选项里，读回时回落到 7 天。
    expect(find.textContaining('最近 7 天'), findsOneWidget);
    expect(find.text('获取账单'), findsOneWidget);
    expect(find.text('测试连接并保存'), findsNothing);
  });

  testWidgets('点修改从底部托盘编辑配置：显示授权码、范围和清空入口', (tester) async {
    final built = buildPage();
    built.store.values[mailSettingsKey] = jsonEncode(
      const MailSettings(
        account: MailboxAccount(
          providerId: 'qq',
          host: 'imap.qq.com',
          username: 'me@qq.com',
          password: 'auth-code',
        ),
        rangeDays: 7,
      ).toJson(),
    );

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    await tester.tap(find.text('修改'));
    await tester.pumpAndSettle();

    expect(find.text('邮箱配置'), findsOneWidget);
    expect(find.text('清空配置'), findsOneWidget);

    final passwordField = find.widgetWithText(TextField, '授权码 / 应用专用密码');
    expect(tester.widget<TextField>(passwordField).obscureText, isTrue);
    await tester.tap(find.byIcon(Icons.visibility_outlined));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(passwordField).obscureText, isFalse);

    await tester.tap(find.text('自定义'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '15');
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final stored = jsonDecode(
      built.store.values[mailSettingsKey]!,
    ) as Map<String, Object?>;
    expect(stored['rangeDays'], 15);
    expect(stored['rangeCustom'], isTrue);
    expect(find.textContaining('最近 15 天'), findsOneWidget);
  });

  testWidgets('托盘里可以清空邮箱配置', (tester) async {
    final built = buildPage();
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

    await tester.tap(find.text('修改'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空配置'));
    await tester.pumpAndSettle();
    expect(find.text('清空邮箱配置'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '清空'));
    await tester.pumpAndSettle();

    expect(built.store.values[mailSettingsKey], isNull);
    expect(find.text('测试连接并保存'), findsOneWidget);
  });

  testWidgets('没有待处理账单时默认收起', (tester) async {
    final inbox = MemoryBillInbox();
    await inbox.save(
      attachment: wechatCsv(),
      source: BillSource.wechatCsv,
      fetchedAt: t0,
    );
    final bill = (await inbox.list()).single;
    await inbox.update(bill.copyWith(state: BillInboxState.parsed));

    final built = buildPage(inbox: inbox);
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

    await tester.scrollUntilVisible(
      find.text('未处理的账单'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('全部已归档'), findsOneWidget);
    expect(find.byIcon(Icons.expand_more), findsOneWidget);

    await tester.tap(find.text('未处理的账单'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.expand_less), findsOneWidget);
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

  testWidgets('密码桶里的码在获取时自动试解，不再要求用户输入', (tester) async {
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

    expect(find.text('微信账单解压密码'), findsNothing);
    expect(find.text('解析'), findsNothing);
    // 解析成功的账单不再留在待处理列表里。
    expect(find.text('微信支付账单(20261001-20261031).zip'), findsNothing);
  });

  testWidgets('没有可用的码时仍然弹出输入框', (tester) async {
    final built = buildPage(
      mailbox: FakeMailbox(attachments: [encryptedZip()]),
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

    await tester.ensureVisible(find.text('解析'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('解析'));
    await tester.pumpAndSettle();

    expect(find.text('微信账单解压密码'), findsOneWidget);
  });

  testWidgets('解压密码开关默认开启，切换后保存并同步悬浮球', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    final ball = FakePasswordBall();
    final built = buildPage(prefs: prefs, passwordBall: ball);

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('自动识别解压密码'));
    await tester.pumpAndSettle();
    expect(find.text('自动解压'), findsNothing);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);

    await tester.tap(find.text('自动识别解压密码'));
    await tester.pumpAndSettle();
    expect(prefs.autoRecognizePasswords, isFalse);
    expect(ball.calls, [false]);
    expect(ball.enabled, isFalse);
  });

  testWidgets('帮助入口说明悬浮球的用法', (tester) async {
    final built = buildPage();

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byIcon(Icons.help_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.help_outline));
    await tester.pumpAndSettle();

    expect(find.text('自动识别解压密码'), findsWidgets);
    expect(find.textContaining('长按悬浮球 1 秒'), findsOneWidget);

    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.textContaining('长按悬浮球 1 秒'), findsNothing);
  });

  testWidgets('打开悬浮球但无障碍服务未运行时给出提示', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    final ball = FakePasswordBall()
      ..enabled = false
      ..issue = PasswordBallIssue.serviceNotRunning;
    final built = buildPage(prefs: prefs, passwordBall: ball);

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('自动识别解压密码'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自动识别解压密码'));
    await tester.pumpAndSettle();

    expect(ball.calls, [true]);
    expect(find.textContaining('无障碍服务未运行'), findsOneWidget);
    expect(find.text('去开启'), findsOneWidget);
  });

  testWidgets('系统版本不支持时禁用开关并说明原因', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    final ball = FakePasswordBall()..supported = false;
    final built = buildPage(prefs: prefs, passwordBall: ball);

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('自动识别解压密码'));
    await tester.pumpAndSettle();
    final toggle = tester.widget<LedgerSwitch>(find.byType(LedgerSwitch));
    expect(toggle.value, isFalse);
    expect(toggle.onChanged, isNull);
    expect(find.textContaining('低于 Android 14'), findsOneWidget);
  });

  testWidgets('长按关闭悬浮球后，导入页开关同步为关闭', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    final ball = FakePasswordBall()..enabled = false;
    final built = buildPage(prefs: prefs, passwordBall: ball);

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();

    expect(prefs.autoRecognizePasswords, isFalse);
    await tester.ensureVisible(find.text('自动识别解压密码'));
    await tester.pumpAndSettle();
    final toggle = tester.widget<LedgerSwitch>(find.byType(LedgerSwitch));
    expect(toggle.value, isFalse);
  });

  testWidgets('在别处长按关闭后，回到前台重新读原生开关', (tester) async {
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    final ball = FakePasswordBall();
    final built = buildPage(prefs: prefs, passwordBall: ball);

    await tester.pumpWidget(MaterialApp(home: built.page));
    await tester.pumpAndSettle();
    expect(
      tester.widget<LedgerSwitch>(find.byType(LedgerSwitch)).value,
      isTrue,
    );

    // 用户在微信里长按关掉球，再切回 App。
    ball.enabled = false;
    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();

    expect(
      tester.widget<LedgerSwitch>(find.byType(LedgerSwitch)).value,
      isFalse,
    );
    expect(prefs.autoRecognizePasswords, isFalse);
  });

  testWidgets('未处理的账单可以收起和展开', (tester) async {
    // 没有密码的压缩包会留在待处理里，用来验证收件箱的收起与展开。
    final built = buildPage(
      mailbox: FakeMailbox(attachments: [encryptedZip()]),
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

    await tester.scrollUntilVisible(
      find.text('未处理的账单'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('未处理的账单'));
    await tester.pumpAndSettle();
    // 获取结果里有一个同名 chip，收件箱标题下还有一行摘要。
    expect(find.text('待解析 1 份'), findsWidgets);
    expect(find.text('微信支付账单(20261001-20261031).zip'), findsOneWidget);

    await tester.tap(find.text('未处理的账单'));
    await tester.pumpAndSettle();
    expect(find.text('微信支付账单(20261001-20261031).zip'), findsNothing);

    await tester.tap(find.text('未处理的账单'));
    await tester.pumpAndSettle();
    expect(find.text('微信支付账单(20261001-20261031).zip'), findsOneWidget);
  });

  testWidgets('解析后压缩包与解压码一起归档，从底部入口可查看', (tester) async {
    final archive = BillArchive(store: MemoryBillArchiveStore());
    await archive.load();
    final built = buildPage(
      mailbox: FakeMailbox(attachments: [encryptedZip()]),
      passwords: knownPasswords(),
      archive: archive,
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

    // 获取时已经用密码桶里的码试解开，直接归档。
    expect(archive.entries, hasLength(1));
    expect(archive.entries.single.password, '123456');

    await tester.scrollUntilVisible(
      find.text('未处理的账单'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    // 没有待处理时默认收起，展开后看导入历史。
    await tester.tap(find.text('未处理的账单'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.textContaining('查看导入历史'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.textContaining('查看导入历史'));
    await tester.pumpAndSettle();

    expect(find.text('导入历史'), findsOneWidget);
    expect(find.text('微信支付账单(20261001-20261031).zip'), findsOneWidget);
    expect(find.textContaining('解压码 123456'), findsOneWidget);
  });
}
