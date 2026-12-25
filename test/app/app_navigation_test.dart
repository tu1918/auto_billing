import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/capture_test_support.dart';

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
import 'package:flowledger/application/usecases/import_local_bills.dart';
import 'package:flowledger/application/usecases/link_paths.dart';
import 'package:flowledger/application/usecases/mail_settings.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/application/usecases/merge_txns.dart';
import 'package:flowledger/application/usecases/edit_txn.dart';
import 'package:flowledger/application/usecases/theme_extensions.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/core/mail_account.dart';
import 'package:flowledger/domain/model/bill_archive.dart';
import 'package:flowledger/domain/model/bill_password.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/tray_page.dart';
import 'package:flowledger/domain/parser/registry.dart' show BillSource;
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
import 'package:flowledger/ports/local_data.dart';
import 'package:flowledger/ports/mailbox.dart';
import 'package:flowledger/ports/secure_store.dart';
import 'package:flowledger/ui/pages/ios_onboarding_page.dart';
import 'package:flowledger/ui/widgets/ledger_glass_surface.dart';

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

  @override
  Future<void> deleteAll() async => values.clear();
}

final class FakeDiagnostics implements Diagnostics {
  @override
  void log(LogLevel level, String event, [Map<String, Object?>? fields]) {}

  @override
  Future<FileRef> exportBundle({Map<String, Object?>? payload}) async =>
      const FileRef('/tmp/diagnostics');
}

final class FakeLocalData implements LocalData {
  @override
  Future<String> exportLedger() async => '/tmp/ledger-export.jsonl';

  @override
  Future<void> eraseAll() async {}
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

Future<BootData> testBootData({
  bool permissionSetupComplete = true,
  bool consented = true,
  ThemeExtensionService? themePacks,
}) async {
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
    const UnsupportedBillingWatcher(source: TxnSource.notify),
    const UnsupportedBillingWatcher(source: TxnSource.sms),
  ]);
  // 这是首页导航测试，不进入首次启动的隐私与权限引导。
  final uiPrefs = UiPrefsUseCase(
    store: MemoryUiPrefsStore(consented: consented),
  );
  await uiPrefs.load();
  // 托盘默认只有首页与规划；导航测试直接点设置与账户，先把这两页加入托盘。
  await uiPrefs.setTrayPages({TrayPage.settings, TrayPage.accounts});
  if (permissionSetupComplete) await uiPrefs.completeAndroidPermissionSetup();
  final mailImport = ImportFromMailboxUseCase(
    mailbox: FakeMailbox(),
    unpacker: FakeUnpacker(),
    inbox: MemoryBillInbox(),
    session: session,
    decode: decodeCsvBytes,
  );
  return BootData(
    session: session,
    dataDirectory: Directory('/tmp/ledger'),
    diagnostics: diagnostics,
    mailSettings: MailSettingsUseCase(store: MemorySecureStore()),
    mailImport: mailImport,
    localBillsImport: ImportLocalBillsUseCase(
      device: device,
      importer: mailImport,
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
        recognizers: legacyRecognitionRegistry(
          notify: parseNotifyEvent,
          sms: parseSmsEvent,
          page: parsePaymentPageEvent,
          method: parsePaymentMethodEvent,
        ),
        diagnostics: diagnostics,
      ),
      diagnostics: diagnostics,
      device: device,
      interval: const Duration(minutes: 5),
    ),
    deviceBridge: device,
    notifier: const UnsupportedTxnNotifier(),
    uiPrefs: uiPrefs,
    billPasswords: BillPasswords(
      store: MemoryBillPasswordStore(),
      clock: FixedClock(),
    ),
    billArchive: BillArchive(store: MemoryBillArchiveStore()),
    localData: FakeLocalData(),
    themePacks: themePacks,
  );
}

void main() {
  testWidgets('iOS 首次引导保留通知与快捷指令入口', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    usePhoneHeight(tester);
    final data = await testBootData();
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    final page = tester.widget<IosOnboardingPage>(
      find.byType(IosOnboardingPage),
    );
    expect(page.notifier, same(data.notifier));
    expect(page.device, same(data.deviceBridge));
  });

  testWidgets('顶部回弹不使用会吞掉玻璃卡片的 stretch shader', (tester) async {
    usePhoneHeight(tester);
    final data = await testBootData();
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.scrollBehavior, isNotNull);
    final indicator = app.scrollBehavior!.buildOverscrollIndicator(
      tester.element(find.text('本月收支').first),
      const SizedBox(),
      const ScrollableDetails.vertical(),
    );
    expect(indicator, isNot(isA<StretchingOverscrollIndicator>()));
  });

  testWidgets('进入默认主题编辑不改变组件配色', (tester) async {
    usePhoneHeight(tester);
    final data = await testBootData();
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();
    // 总资产卡在账户页签。
    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();

    LedgerGlassSurface assetsSurface() => tester.widget<LedgerGlassSurface>(
      find
          .ancestor(
            of: find.text('总资产').first,
            matching: find.byType(LedgerGlassSurface),
          )
          .first,
    );

    expect(assetsSurface().color, const Color(0xFF123E35));
    await tester.longPress(find.text('总资产').first);
    await tester.pumpAndSettle();

    expect(assetsSurface().color, const Color(0xFF123E35));
  });

  testWidgets('未同意隐私政策时先进入同意页，拒绝后进入账本', (tester) async {
    usePhoneHeight(tester);
    final data = await testBootData(consented: false);
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('数据用途及存储说明'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('privacy-decline-button')),
      300,
    );
    await tester.tap(find.byKey(const ValueKey('privacy-decline-button')));
    await tester.pumpAndSettle();

    expect(find.text('数据用途及存储说明'), findsNothing);
    expect(find.byKey(const ValueKey('tray-tab-settings')), findsOneWidget);
  });

  testWidgets('未完成权限引导时先进入权限页', (tester) async {
    usePhoneHeight(tester);
    final data = await testBootData(permissionSetupComplete: false);
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(find.text('开启自动记账'), findsOneWidget);
    expect(find.text('短信权限'), findsOneWidget);
    expect(find.byKey(const ValueKey('tray-tab-settings')), findsNothing);
  });

  testWidgets('首页顶栏不放按钮，导入与设置收进底栏页签', (tester) async {
    tester.view.physicalSize = const Size(800, 3600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final data = await testBootData();
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    expect(find.byTooltip('导入账单'), findsNothing);
    expect(find.byTooltip('设置'), findsNothing);
    expect(find.byTooltip('账户与余额'), findsNothing);
    expect(find.byTooltip('流水'), findsNothing);
    expect(find.text('这里显示全部账单流水'), findsOneWidget);

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.theme?.colorScheme.primary, const Color(0xFF123E35));
    expect(app.theme?.scaffoldBackgroundColor, const Color(0xFFF4F6F2));

    await tester.tap(find.byKey(const ValueKey('tray-tab-settings')));
    await tester.pumpAndSettle();
    expect(find.text('设置'), findsWidgets);
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('跟随系统'), findsOneWidget);

    expect(find.text('自动记账采集'), findsOneWidget);

    expect(find.text('保持自动记账运行'), findsOneWidget);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.system,
    );

    expect(find.text('账单导入'), findsOneWidget);
    await tester.tap(find.text('账单导入'));
    await tester.pumpAndSettle();
    expect(find.text('导入账单'), findsOneWidget);
    expect(find.text('邮箱配置'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('跟随系统'),
      -200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('settings-theme-choice')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-theme-choice')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('暗夜模式'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );

    await tester.drag(
      find.byKey(const ValueKey('settings-list')),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    expect(find.text('本地数据'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('tray-tab-accounts')).first);
    await tester.pumpAndSettle();
    expect(find.text('这里管理账户与待收对象'), findsOneWidget);
  });

  testWidgets('导入页的已获取账单下面可以进入解压密码管理', (tester) async {
    usePhoneHeight(tester);
    final data = await testBootData();
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('tray-tab-settings')));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('账单导入'),
      find.byType(ListView).first,
      const Offset(0, -300),
    );
    await Scrollable.ensureVisible(
      tester.element(find.text('账单导入')),
      alignment: 0.2,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('账单导入'));
    await tester.pumpAndSettle();

    expect(find.text('解压密码'), findsOneWidget);
    await tester.tap(find.text('解压密码'));
    await tester.pumpAndSettle();

    expect(find.text('这里保存识别过的账单解压码'), findsOneWidget);
    expect(find.text('添加'), findsOneWidget);
  });

  testWidgets('导入历史去对账关掉导入链路并落到流水页高亮', (tester) async {
    usePhoneHeight(tester);
    final data = await testBootData();
    await data.session.run((tx) async {
      tx.append(
        (id, now) => Parsed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          rawId: 'r1',
          parserVersion: 1,
          drafts: [
            TxnDraft(
              accountHint: '零钱',
              occurredAt: DateTime(2026, 11, 6, 9),
              amountCents: 1200,
              direction: Direction.outflow,
              counterparty: '便利店',
              description: '午饭',
              externalId: 'E1',
              status: TxnStatus.ok,
              flowHint: FlowHint.none,
              rowIndex: 1,
            ),
          ],
          issues: const [],
        ),
      );
    });
    await data.billArchive.load();
    await data.billArchive.add(
      BillArchiveEntry(
        id: 'b1',
        fileName: '微信支付账单.csv',
        source: BillSource.wechatCsv,
        parsedAt: DateTime(2026, 11, 8),
        newTxns: 1,
        newItems: [
          BillArchiveTxn(
            occurredAt: DateTime(2026, 11, 6, 9),
            amountCents: 1200,
            direction: Direction.outflow,
            counterparty: '便利店',
            description: '午饭',
            txnId: 'txn:r1:1',
          ),
        ],
      ),
    );

    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('tray-tab-settings')));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(
      find.text('账单导入'),
      find.byType(ListView).first,
      const Offset(0, -300),
    );
    await Scrollable.ensureVisible(
      tester.element(find.text('账单导入')),
      alignment: 0.2,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('账单导入'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('未处理的账单'));
    await tester.tap(find.text('未处理的账单'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('查看导入历史（1）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看导入历史（1）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('微信支付账单.csv'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('去流水页对账 1 笔'));
    await tester.pumpAndSettle();

    // 导入页与导入历史一起关闭，直接回到首页并高亮这一笔。
    expect(find.text('邮箱配置'), findsNothing);
    expect(find.text('总资产'), findsNothing);
    expect(find.byKey(const ValueKey('page-tool-txnSearch')), findsOneWidget);
    expect(find.byKey(const ValueKey('txn-reveal-txn:r1:1')), findsOneWidget);

    // 等高亮计时器结束，避免测试结束时报 pending timer。
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('txn-reveal-txn:r1:1')), findsNothing);
  });

  testWidgets('应用内容保留整页快照边界供颜色吸管使用', (tester) async {
    usePhoneHeight(tester);
    final data = await testBootData();
    await tester.pumpWidget(FlowLedgerApp(boot: () async => data));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('color-sample-surface')), findsOneWidget);
  });
}
