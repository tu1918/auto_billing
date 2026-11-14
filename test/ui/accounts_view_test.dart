import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/account_prefs.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/infra/store/account_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ui/widgets/accounts_view.dart';

final t0 = DateTime(2026, 12, 1, 12);

final class MutableClock implements Clock {
  MutableClock(this.value);

  DateTime value;

  @override
  DateTime now() => value;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> importedSession({Clock? clock}) async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: clock ?? MutableClock(t0),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await ImportBillUseCase(session: session, decode: decodeCsvBytes)(
    bytes: File('test/fixtures/wechat_sample.csv').readAsBytesSync(),
    source: BillSource.wechatCsv,
    rangeStart: DateTime(2026, 10, 1),
    rangeEnd: DateTime(2026, 11, 30),
  );
  return session;
}

Widget accountsView(
  LedgerSession session, {
  AccountPrefsUseCase? prefs,
}) => MaterialApp(
  home: Scaffold(
    body: AccountsView(
      session: session,
      claim: ClaimAccountUseCase(session: session),
      accountPrefs:
          prefs ?? AccountPrefsUseCase(store: MemoryAccountPrefsStore()),
      merge: MergeAccountsUseCase(session: session),
    ),
  ),
);

void main() {
  testWidgets('注册账户后列表移动到已校准并写回账本', (tester) async {
    final session = await importedSession();
    await tester.pumpWidget(accountsView(session));

    expect(find.text('2 个账户'), findsOneWidget);
    expect(find.text('账户资产'), findsOneWidget);
    expect(find.text('2 个未注册账户'), findsOneWidget);
    expect(find.text('未注册账户'), findsOneWidget);
    expect(find.text('注册'), findsNWidgets(2));

    final wechatTile = find.ancestor(
      of: find.text('零钱'),
      matching: find.byType(ListTile),
    );
    await tester.tap(
      find.descendant(of: wechatTile, matching: find.text('注册')),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), '100.00');
    await tester.tap(find.widgetWithText(FilledButton, '注册'));
    await tester.pumpAndSettle();

    expect(find.text('已校准'), findsOneWidget);
    expect(find.textContaining('已更新'), findsOneWidget);

    final account = session.view.accounts.firstWhere(
      (item) => item.id == 'acct:零钱',
    );
    expect(account.claimed, isTrue);
    expect(account.openingBalanceCents, 10000);
    expect(session.view.assetsCents, 10000);
  });

  testWidgets('暂时忽略的未注册账户从列表和计数里消失', (tester) async {
    final session = await importedSession();
    final store = MemoryAccountPrefsStore(['acct:零钱']);
    await tester.pumpWidget(
      accountsView(session, prefs: AccountPrefsUseCase(store: store)),
    );
    await tester.pumpAndSettle();

    expect(find.text('1 个未注册账户'), findsOneWidget);
    expect(find.text('零钱'), findsNothing);
    expect(find.text('招商银行储蓄卡(1234)'), findsOneWidget);
    expect(find.text('已忽略 1 个未注册账户，可在「管理」里恢复'), findsOneWidget);
  });

  testWidgets('金额不合法时留在对话框里提示', (tester) async {
    final session = await importedSession();
    await tester.pumpWidget(accountsView(session));

    await tester.tap(find.text('注册').first);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), 'abc');
    await tester.tap(find.widgetWithText(FilledButton, '注册'));
    await tester.pumpAndSettle();

    expect(find.text('请输入有效金额，例如 1234.56'), findsOneWidget);
    expect(session.view.assetsCents, 0);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('校准预填当前推算余额，保存后以新基准重算', (tester) async {
    final clock = MutableClock(DateTime(2026, 11, 5));
    final session = await importedSession(clock: clock);
    final claim = ClaimAccountUseCase(session: session);
    await claim(
      accountId: 'acct:零钱',
      name: '微信零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 10000,
    );

    // 注册后又有 12.00 支出和 200.00 收入，推算余额 288.00。
    expect(session.view.balancesCents['acct:零钱'], 28800);
    clock.value = t0;

    await tester.pumpWidget(accountsView(session));

    final tile = find.ancestor(
      of: find.text('微信零钱'),
      matching: find.byType(ListTile),
    );
    await tester.tap(find.descendant(of: tile, matching: find.text('校准')));
    await tester.pumpAndSettle();

    expect(find.text('校准「微信零钱」'), findsOneWidget);
    expect(find.text('288.00'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '200.00');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(session.view.balancesCents['acct:零钱'], 20000);
    expect(session.view.assetsCents, 20000);
  });

  testWidgets('手动添加只有余额的账户后会计入资产', (tester) async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: MutableClock(t0),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();

    await tester.pumpWidget(accountsView(session));

    await tester.tap(find.widgetWithText(FilledButton, '添加账户'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), '零钱通');
    await tester.enterText(find.byType(TextFormField).at(1), '500.00');
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();

    final account = session.view.accounts.single;
    expect(account.id, 'acct:零钱通');
    expect(account.claimed, isTrue);
    expect(account.type, AccountType.wechatWallet);
    expect(session.view.balancesCents['acct:零钱通'], 50000);
    expect(session.view.assetsCents, 50000);
    expect(find.text('零钱通'), findsOneWidget);
  });

  testWidgets('360dp 窄屏与长账户名不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = await importedSession();
    await ClaimAccountUseCase(session: session)(
      name: '招商银行储蓄卡(1234) · 这是一张名称特别长的工资卡',
      type: AccountType.bankCard,
      openingBalanceCents: 10000,
    );
    await tester.pumpWidget(accountsView(session));
    await tester.pumpAndSettle();

    expect(find.text('账户资产'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('两个账户可以合并成一个逻辑账户', (tester) async {
    final session = await importedSession();
    await tester.pumpWidget(accountsView(session));

    expect(find.text('2 个账户'), findsOneWidget);
    expect(find.text('添加'), findsNothing);
    expect(find.text('合并'), findsNothing);

    await tester.tap(find.text('管理'));
    await tester.pumpAndSettle();
    expect(find.text('账户管理'), findsOneWidget);

    await tester.tap(find.text('合并'));
    await tester.pumpAndSettle();
    expect(find.text('合并账户'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '合并'));
    await tester.pumpAndSettle();

    expect(find.text('1 个账户'), findsOneWidget);
    expect(find.textContaining('已合并到'), findsOneWidget);

    final view = session.view;
    expect(view.accounts, hasLength(1));
    expect(view.accounts.single.id, 'acct:零钱');
    expect(view.txns.every((txn) => txn.accountId == 'acct:零钱'), isTrue);
  });
}
