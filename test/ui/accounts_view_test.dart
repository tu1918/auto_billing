import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/account_prefs.dart';
import 'package:flowledger/application/usecases/advances.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/application/usecases/parties.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/infra/store/account_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';

import 'package:flowledger/ui/widgets/account_merge_dialog.dart';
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

Future<LedgerSession> importedSessionWithSecondCash() async {
  final session = await importedSession();
  await ClaimAccountUseCase(session: session)(
    accountId: 'acct:零钱B',
    name: '零钱B',
    type: AccountType.wechatWallet,
    openingBalanceCents: 1000,
  );
  await ClaimAccountUseCase(session: session)(
    accountId: 'acct:花呗',
    name: '花呗',
    type: AccountType.huabei,
    openingBalanceCents: -2000,
  );
  return session;
}

Widget accountsView(
  LedgerSession session, {
  AccountPrefsUseCase? prefs,
  bool batchMode = false,
}) => MaterialApp(
  home: Scaffold(
    body: AccountsView(
      session: session,
      claim: ClaimAccountUseCase(session: session),
      accountPrefs:
          prefs ?? AccountPrefsUseCase(store: MemoryAccountPrefsStore()),
      merge: MergeAccountsUseCase(session: session),
      batchMode: batchMode,
      onBatchExit: () {},
    ),
  ),
);

void main() {
  testWidgets('合并弹层支持批量选择并返回保留账户', (tester) async {
    final session = await importedSession();
    final accounts = session.view.accounts;
    AccountMergeSelection? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(builder: (context) => const Text('ready')),
        ),
      ),
    );
    final context = tester.element(find.text('ready'));
    final future = showAccountMergeDialog(
      context,
      accounts: accounts,
      initialFromIds: {'acct:零钱'},
      initialIntoId: 'acct:招商银行储蓄卡(1234)',
    );
    future.then((value) => selection = value);
    await tester.pumpAndSettle();

    expect(find.text('选择保留账户'), findsOneWidget);

    await tester.tap(find.text('合并'));
    await tester.pumpAndSettle();
    final result = await future;
    expect(result?.fromIds, {'acct:零钱'});
    expect(result?.intoId, 'acct:招商银行储蓄卡(1234)');
    expect(selection, same(result));
  });

  testWidgets('合并弹层可从初始全部来源中选择保留账户', (tester) async {
    final session = await importedSession();
    AccountMergeSelection? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(builder: (context) => const Text('ready')),
        ),
      ),
    );
    final context = tester.element(find.text('ready'));
    final future = showAccountMergeDialog(
      context,
      accounts: session.view.accounts,
      initialFromIds: {'acct:零钱', 'acct:招商银行储蓄卡(1234)'},
    );
    future.then((value) => selection = value);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('account-merge-into-acct:招商银行储蓄卡(1234)')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-merge-confirm')));
    final result = await future;
    expect(result?.intoId, 'acct:招商银行储蓄卡(1234)');
    expect(result?.fromIds, {'acct:零钱'});
    expect(selection, same(result));
  });

  testWidgets('账户批量模式可忽略并恢复多个账户', (tester) async {
    final session = await importedSession();
    final prefs = AccountPrefsUseCase(store: MemoryAccountPrefsStore());
    await tester.pumpWidget(
      accountsView(session, prefs: prefs, batchMode: true),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('account-batch-select-acct:零钱')),
    );
    await tester.tap(
      find.byKey(const ValueKey('account-batch-select-acct:招商银行储蓄卡(1234)')),
    );
    await tester.pumpAndSettle();
    expect(find.text('已选 2 个账户'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('account-batch-ignore')));
    await tester.pumpAndSettle();
    expect(await prefs.loadIgnored(), {'acct:零钱', 'acct:招商银行储蓄卡(1234)'});

    await tester.tap(
      find.byKey(const ValueKey('account-batch-select-acct:零钱')),
    );
    await tester.tap(
      find.byKey(const ValueKey('account-batch-select-acct:招商银行储蓄卡(1234)')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-batch-restore')));
    await tester.pumpAndSettle();
    expect(await prefs.loadIgnored(), isEmpty);
  });

  testWidgets('批量模式只能合并已选的同大类账户', (tester) async {
    final session = await importedSessionWithSecondCash();
    final prefs = AccountPrefsUseCase(store: MemoryAccountPrefsStore());
    await tester.pumpWidget(
      accountsView(session, prefs: prefs, batchMode: true),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('account-batch-select-acct:零钱')),
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('account-batch-select-acct:零钱B')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-batch-merge')));
    await tester.pumpAndSettle();

    expect(find.text('选择保留账户'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('account-merge-into-acct:零钱B')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('account-merge-into-acct:招商银行储蓄卡(1234)')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('account-merge-into-acct:零钱B')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-merge-confirm')));
    await tester.pumpAndSettle();

    final remaining = session.view.accounts
        .where((account) => !account.deleted)
        .map((account) => account.id)
        .toSet();
    expect(remaining.contains('acct:零钱B'), isTrue);
    expect(remaining.contains('acct:零钱'), isFalse);
    expect(remaining.contains('acct:招商银行储蓄卡(1234)'), isTrue);
  });

  testWidgets('注册在账户详情里完成，注册后移到「我的账户」', (tester) async {
    final session = await importedSession();
    await tester.pumpWidget(accountsView(session));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('account-row-acct:零钱')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('account-row-acct:招商银行储蓄卡(1234)')),
      findsOneWidget,
    );
    expect(find.text('未注册账户'), findsOneWidget);
    expect(find.text('我的账户'), findsNothing);
    expect(find.text('管理'), findsNothing);
    expect(find.text('校准'), findsNothing);
    expect(find.textContaining('校准于'), findsNothing);

    await tester.tap(find.text('零钱'));
    await tester.pumpAndSettle();

    expect(find.text('当前余额'), findsOneWidget);
    await tester.tap(find.text('注册并登记余额'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), '100.00');
    await tester.tap(find.widgetWithText(FilledButton, '注册'));
    await tester.pumpAndSettle();

    final account = session.view.accounts.firstWhere(
      (item) => item.id == 'acct:零钱',
    );
    expect(account.claimed, isTrue);
    expect(account.openingBalanceCents, 10000);
    expect(session.view.assetsCents, 10000);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();

    expect(find.text('1 个未注册账户'), findsNothing);
    expect(find.text('未注册账户'), findsOneWidget);
    expect(find.text('我的账户'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('未注册账户')).dy,
      lessThan(tester.getTopLeft(find.text('我的账户')).dy),
    );
  });

  testWidgets('已忽略账户排在页面最下面，可以直接恢复', (tester) async {
    final session = await importedSession();
    final store = MemoryAccountPrefsStore(['acct:零钱']);
    await tester.pumpWidget(
      accountsView(session, prefs: AccountPrefsUseCase(store: store)),
    );
    await tester.pumpAndSettle();

    expect(find.text('未注册账户'), findsOneWidget);
    expect(find.text('已忽略账户'), findsOneWidget);
    expect(find.text('零钱'), findsOneWidget);
    expect(find.text('恢复'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('未注册账户')).dy,
      lessThan(tester.getTopLeft(find.text('已忽略账户')).dy),
    );

    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();

    expect(await store.loadIgnored(), isEmpty);
    expect(find.text('已忽略账户'), findsNothing);
    expect(find.text('未注册账户'), findsOneWidget);
  });

  testWidgets('金额不合法时留在对话框里提示', (tester) async {
    final session = await importedSession();
    await tester.pumpWidget(accountsView(session));
    await tester.pumpAndSettle();

    await tester.tap(find.text('零钱'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('注册并登记余额'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField), 'abc');
    await tester.tap(find.widgetWithText(FilledButton, '注册'));
    await tester.pumpAndSettle();

    expect(find.text('请输入有效金额，例如 1234.56'), findsOneWidget);
    expect(session.view.assetsCents, 0);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('列表底部的添加入口只创建资金账户', (tester) async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: MutableClock(t0),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();

    await tester.pumpWidget(accountsView(session));

    final addEntry = find.byKey(const ValueKey('accounts-add-entry'));
    await tester.ensureVisible(addEntry);
    await tester.pumpAndSettle();
    await tester.tap(addEntry);
    await tester.pumpAndSettle();

    expect(find.text('添加资金账户'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, '花呗'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('funding-account-name')),
      '招商银行储蓄卡',
    );
    await tester.enterText(
      find.byKey(const ValueKey('funding-account-opening')),
      '100.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();

    final account = session.view.accounts.single;
    expect(account.id, 'acct:招商银行储蓄卡');
    expect(account.claimed, isTrue);
    expect(account.type, AccountType.bankCard);
    expect(session.view.balancesCents['acct:招商银行储蓄卡'], 10000);
    expect(find.text('我的账户'), findsOneWidget);
  });

  testWidgets('账户页不再提供智能还款计划入口', (tester) async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: MutableClock(t0),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();

    await tester.pumpWidget(accountsView(session));

    final addEntry = find.byKey(const ValueKey('accounts-add-entry'));
    await tester.ensureVisible(addEntry);
    await tester.pumpAndSettle();
    await tester.tap(addEntry);
    await tester.pumpAndSettle();

    expect(find.text('信贷账户'), findsNothing);
    expect(find.text('待收对象'), findsNothing);
    expect(find.text('添加资金账户'), findsWidgets);
  });

  testWidgets('添加资金账户的类型在窄屏下不溢出', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final session = LedgerSession(
      store: MemoryStore(),
      clock: MutableClock(t0),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();

    await tester.pumpWidget(accountsView(session));
    final addEntry = find.byKey(const ValueKey('accounts-add-entry'));
    await tester.ensureVisible(addEntry);
    await tester.pumpAndSettle();
    await tester.tap(addEntry);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, '银行卡'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, '现金'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('负债账户仍在统一核算中，但不出现在账户页', (tester) async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: MutableClock(t0),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    await ClaimAccountUseCase(session: session)(
      name: '花呗',
      type: AccountType.huabei,
      openingBalanceCents: -10000,
    );

    await tester.pumpWidget(accountsView(session));
    await tester.pumpAndSettle();

    expect(session.view.debtBalanceCents, 10000);
    expect(find.text('我的账户'), findsNothing);
    expect(find.text('花呗'), findsNothing);
    expect(find.text('待还'), findsNothing);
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

    expect(tester.takeException(), isNull);
  });

  testWidgets('外部垫付按对象汇总到「待收」，点开是对象详情', (tester) async {
    final session = await importedSession();
    final expense = session.view.txnsOf().firstWhere(
      (txn) => txn.flow == FlowKind.expense && txn.amountCents > 0,
    );
    await PartyUseCase(session: session).add('示例公司');
    await AdvanceUseCase(session: session)
        .markReimbursable(txnId: expense.id, externalParty: '示例公司');

    await tester.pumpWidget(accountsView(session));
    await tester.pumpAndSettle();

    expect(find.text('待收'), findsOneWidget);
    expect(find.text('按预计可收回计入总资产'), findsOneWidget);
    expect(find.text('示例公司'), findsOneWidget);
    expect(find.text('待还'), findsNothing);
    expect(find.text('管理对象'), findsNothing);

    final row = find.byKey(const ValueKey('party-row-示例公司'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(find.text('预计可收回'), findsOneWidget);
    expect(find.text('这个对象的流水'), findsOneWidget);
    expect(find.byKey(const ValueKey('party-add')), findsOneWidget);
  });

  testWidgets('没有往来数据时，底部添加入口也不再创建待收对象', (tester) async {
    final session = await importedSession();
    await tester.pumpWidget(accountsView(session));
    await tester.pumpAndSettle();

    expect(session.view.borrows, isEmpty);
    final addEntry = find.byKey(const ValueKey('accounts-add-entry'));
    await tester.ensureVisible(addEntry);
    await tester.pumpAndSettle();
    await tester.tap(addEntry);
    await tester.pumpAndSettle();

    expect(find.text('待收对象'), findsNothing);
    expect(find.text('信贷账户'), findsNothing);
    expect(find.text('添加资金账户'), findsWidgets);
    expect(session.view.parties.byName('示例公司'), isNull);
  });

  testWidgets('没有流水的账户可以从菜单删除', (tester) async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: MutableClock(t0),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    await ClaimAccountUseCase(session: session)(
      accountId: 'acct:现金',
      name: '现金',
      type: AccountType.cash,
      openingBalanceCents: 5000,
    );

    await tester.pumpWidget(accountsView(session));
    await tester.pumpAndSettle();
    expect(find.text('现金'), findsWidgets);

    await tester.longPress(find.byKey(const ValueKey('account-row-acct:现金')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除账户…'));
    await tester.pumpAndSettle();
    expect(find.text('删除「现金」？'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(session.view.accounts.single.deleted, isTrue);
    expect(find.text('现金'), findsNothing);
    expect(find.textContaining('已删除「现金」'), findsOneWidget);
  });

  testWidgets('长按合并先批量选同大类账户，再在已选中账户里选保留账户', (tester) async {
    final session = await importedSessionWithSecondCash();
    await tester.pumpWidget(accountsView(session));
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(const ValueKey('account-row-acct:零钱')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('合并到其他账户…'));
    await tester.pumpAndSettle();

    expect(find.text('选择合并账户'), findsOneWidget);
    expect(find.textContaining('已选 1 个「我的账户」'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('account-batch-select-acct:零钱B')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('已选 2 个「我的账户」'), findsOneWidget);

    // 智能还款计划背后的负债账户不出现在账户页，也不能混入资金账户合并。
    expect(
      find.byKey(const ValueKey('account-batch-select-acct:花呗')),
      findsNothing,
    );
    expect(find.textContaining('已选 2 个「我的账户」'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('account-merge-selection-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.text('选择保留账户'), findsOneWidget);

    expect(
      find.byKey(const ValueKey('account-merge-into-acct:零钱B')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('account-merge-into-acct:招商银行储蓄卡(1234)')),
      findsNothing,
    );

    await tester.tap(find.byKey(const ValueKey('account-merge-into-acct:零钱B')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-merge-confirm')));
    await tester.pumpAndSettle();

    final remaining = session.view.accounts
        .where((account) => !account.deleted)
        .map((account) => account.id)
        .toSet();
    expect(remaining.contains('acct:零钱B'), isTrue);
    expect(remaining.contains('acct:零钱'), isFalse);
    expect(remaining.contains('acct:招商银行储蓄卡(1234)'), isTrue);
    expect(find.textContaining('已合并到'), findsOneWidget);
  });
}
