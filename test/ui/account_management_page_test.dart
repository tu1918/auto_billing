import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
import 'package:flowledger/application/usecases/merge_accounts.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ui/pages/account_management_page.dart';

final t0 = DateTime(2026, 12, 1, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> importedSession() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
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

Widget managementPage(LedgerSession session) => MaterialApp(
  home: AccountManagementPage(
    session: session,
    claim: ClaimAccountUseCase(session: session),
    merge: MergeAccountsUseCase(session: session),
  ),
);

void main() {
  testWidgets('按待认领与已校准分组，并显示账户数与总资产', (tester) async {
    final session = await importedSession();
    await tester.pumpWidget(managementPage(session));

    expect(find.text('账户管理'), findsOneWidget);
    expect(find.text('2 个账户'), findsOneWidget);
    expect(find.text('2 个待认领 · 总资产 ¥ 0.00'), findsOneWidget);
    expect(find.text('待认领'), findsOneWidget);
    expect(find.text('已校准'), findsNothing);
    expect(find.text('零钱'), findsOneWidget);
    expect(find.text('招商银行储蓄卡(1234)'), findsOneWidget);
    expect(find.byTooltip('管理「零钱」'), findsOneWidget);
  });

  testWidgets('点添加账户后写入账本并计入总资产', (tester) async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();

    await tester.pumpWidget(managementPage(session));
    expect(find.text('还没有账户'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '添加账户'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, '账户名称'), '零钱通');
    await tester.enterText(
      find.widgetWithText(TextFormField, '当前余额（元）'),
      '500.00',
    );
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await tester.pumpAndSettle();

    final account = session.view.accounts.single;
    expect(account.id, 'acct:零钱通');
    expect(account.claimed, isTrue);
    expect(session.view.assetsCents, 50000);
    expect(find.text('零钱通'), findsOneWidget);
    expect(find.text('已添加「零钱通」'), findsOneWidget);
  });

  testWidgets('账户菜单可以认领并录入余额', (tester) async {
    final session = await importedSession();
    await tester.pumpWidget(managementPage(session));

    await tester.tap(find.byTooltip('管理「零钱」'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('认领并录入余额…'));
    await tester.pumpAndSettle();

    expect(find.text('认领「零钱」'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '100.00');
    await tester.tap(find.widgetWithText(FilledButton, '认领'));
    await tester.pumpAndSettle();

    expect(find.text('1 个待认领 · 总资产 ¥ 100.00'), findsOneWidget);
    expect(find.text('已校准'), findsOneWidget);
    expect(find.textContaining('已更新'), findsOneWidget);

    final account = session.view.accounts.firstWhere(
      (item) => item.id == 'acct:零钱',
    );
    expect(account.claimed, isTrue);
    expect(session.view.assetsCents, 10000);
  });

  testWidgets('账户菜单可以把这个账户合并到其他账户', (tester) async {
    final session = await importedSession();
    await tester.pumpWidget(managementPage(session));

    await tester.tap(find.byTooltip('管理「零钱」'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('合并到其他账户…'));
    await tester.pumpAndSettle();

    expect(find.text('合并账户'), findsOneWidget);
    expect(find.text('零钱 · 微信零钱'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '合并'));
    await tester.pumpAndSettle();

    expect(session.view.accounts, hasLength(1));
    expect(session.view.accounts.single.id, 'acct:招商银行储蓄卡(1234)');
    expect(find.text('已合并到「招商银行储蓄卡(1234)」'), findsOneWidget);
    expect(find.text('1 个账户'), findsOneWidget);
  });
}
