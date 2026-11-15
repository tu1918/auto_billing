import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/app/app.dart';
import 'package:flowledger/app/bootstrap.dart';
import 'package:flowledger/application/capture/capture_runner.dart';
import 'package:flowledger/application/capture/watcher_parsers.dart';
import 'package:flowledger/application/capture/watcher_registry.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/account_prefs.dart';
import 'package:flowledger/application/usecases/bill_archive.dart';
import 'package:flowledger/application/usecases/bill_passwords.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/capture_events.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/delete_txn.dart';
import 'package:flowledger/application/usecases/import_from_mailbox.dart';
import 'package:flowledger/application/usecases/link_paths.dart';
import 'package:flowledger/application/usecases/mail_settings.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/application/usecases/merge_txns.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/parser/notify.dart';
import 'package:flowledger/domain/parser/sms.dart';
import 'package:flowledger/infra/capture/unsupported_billing_watcher.dart';
import 'package:flowledger/infra/device/unsupported_device_bridge.dart';
import 'package:flowledger/ports/bill_password_store.dart';
import 'package:flowledger/infra/mail/memory_bill_inbox.dart';
import 'package:flowledger/infra/notify/unsupported_txn_notifier.dart';
import 'package:flowledger/infra/store/account_prefs_store.dart';
import 'package:flowledger/infra/store/file_bill_archive_store.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ports/bill_unpacker.dart';
import 'package:flowledger/ports/diagnostics.dart';
import 'package:flowledger/ports/mailbox.dart';
import 'package:flowledger/ports/secure_store.dart';

import '../ui/phone_viewport.dart';

final class FixedClock implements Clock {
  @override
  DateTime now() => DateTime(2026, 11, 8, 12);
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

final class FakeDiagnostics implements Diagnostics {
  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics');
}

final class FakeMailbox implements MailboxSource {
  @override
  Future<void> verify(MailboxAccount account) async {}

  @override
  Future<MailboxScan> fetchBillAttachments({
    required MailboxAccount account,
    required DateTime since,
  }) async => MailboxScan.empty;
}

final class FakeUnpacker implements BillUnpacker {
  @override
  Future<List<UnpackedBill>> unpack(
    List<int> bytes, {
    String? fileName,
    String? password,
  }) async => const [];
}

final class MemoryBillPasswordStore implements BillPasswordStore {
  BillPasswordBook book = BillPasswordBook.empty();

  @override
  Future<BillPasswordBook> load() async => book;

  @override
  Future<void> save(BillPasswordBook next) async => book = next;
}

Future<BootData> testBootData() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'test',
  );
  await session.load();
  final diagnostics = FakeDiagnostics();
  const device = UnsupportedDeviceBridge();
  final registry = WatcherRegistry([
    const UnsupportedBillingWatcher(
      source: TxnSource.notify,
      parserVersion: notifyParserVersion,
      parser: parseNotifyEvent,
    ),
    const UnsupportedBillingWatcher(
      source: TxnSource.sms,
      parserVersion: smsParserVersion,
      parser: parseSmsEvent,
    ),
  ]);
  return BootData(
    session: session,
    dataDirectory: Directory('/tmp/ledger'),
    diagnostics: diagnostics,
    mailSettings: MailSettingsUseCase(store: MemorySecureStore()),
    mailImport: ImportFromMailboxUseCase(
      mailbox: FakeMailbox(),
      unpacker: FakeUnpacker(),
      inbox: MemoryBillInbox(),
      session: session,
      decode: decodeCsvBytes,
    ),
    claimAccount: ClaimAccountUseCase(session: session),
    accountPrefs: AccountPrefsUseCase(store: MemoryAccountPrefsStore()),
    mergeAccounts: MergeAccountsUseCase(session: session),
    editTxn: EditTxnUseCase(session: session),
    confirmTxnMerge: ConfirmTxnMergeUseCase(session: session),
    rejectTxnMerge: RejectTxnMergeUseCase(session: session),
    linkPaths: LinkPathsUseCase(session: session),
    addTxn: AddTxnUseCase(session: session),
    deleteTxn: DeleteTxnUseCase(session: session),
    captureRunner: CaptureRunner(
      registry: registry,
      capture: CaptureEventsUseCase(
        session: session,
        registry: registry,
        diagnostics: diagnostics,
      ),
      diagnostics: diagnostics,
      device: device,
      interval: const Duration(minutes: 5),
    ),
    deviceBridge: device,
    notifier: const UnsupportedTxnNotifier(),
    uiPrefs: UiPrefsUseCase(store: MemoryUiPrefsStore()),
    billPasswords: BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    ),
    billArchive: BillArchive(store: MemoryBillArchiveStore()),
  );
}

void main() {
  testWidgets('首页是导入与设置，左右视图可切换', (tester) async {
    usePhoneHeight(tester);
    final data = await testBootData();
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    expect(find.byTooltip('导入账单'), findsOneWidget);
    expect(find.byTooltip('设置'), findsOneWidget);
    expect(find.byTooltip('账户与余额'), findsNothing);
    expect(find.byTooltip('流水'), findsNothing);
    expect(find.text('还没有流水'), findsOneWidget);

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.theme?.colorScheme.primary, const Color(0xFF123E35));
    expect(app.theme?.scaffoldBackgroundColor, const Color(0xFFF4F6F2));

    await tester.tap(find.byTooltip('导入账单'));
    await tester.pumpAndSettle();
    expect(find.text('导入账单'), findsOneWidget);
    expect(find.text('邮箱配置'), findsOneWidget);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')));
    await tester.pumpAndSettle();
    expect(find.text('还没有账户'), findsOneWidget);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('跟随系统'), findsOneWidget);
    expect(find.text('自动记账采集'), findsOneWidget);
    expect(find.text('保持自动记账运行'), findsOneWidget);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );

    await tester.tap(find.text('暗夜模式'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );

    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(find.text('本地数据'), findsOneWidget);
  });

  testWidgets('导入页的已获取账单下面可以进入解压密码管理', (tester) async {
    usePhoneHeight(tester);
    final data = await testBootData();
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('导入账单'));
    await tester.pumpAndSettle();

    expect(find.text('解压密码'), findsOneWidget);
    await tester.tap(find.text('解压密码'));
    await tester.pumpAndSettle();

    expect(find.text('还没有记录到解压码'), findsOneWidget);
    expect(find.text('添加'), findsOneWidget);
  });
}
