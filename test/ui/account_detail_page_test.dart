import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/import_bill.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/infra/text/text_decoder.dart';
import 'package:flowledger/ui/pages/account_detail_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_glass_card.dart';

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

void main() {
  testWidgets('账户余额主卡使用主题种子色而不是生成的重点色', (tester) async {
    const source = '''
{
  "schema": 1,
  "id": "semantic-colors",
  "name": "颜色角色",
  "version": 1,
  "light": {
    "seed": "#6EB0E8",
    "primary": "#3B6187",
    "onPrimary": "#FFFFFF"
  }
}
''';
    final theme = buildLedgerTheme(Brightness.light, parseThemeTokens(source));
    final session = await importedSession();
    final claim = ClaimAccountUseCase(session: session);
    await claim(
      accountId: 'acct:零钱',
      name: '微信零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 10000,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: AccountDetailPage(
          session: session,
          claim: claim,
          accountId: 'acct:零钱',
        ),
      ),
    );

    final card = tester.widget<LedgerGlassCard>(
      find
          .ancestor(
            of: find.text('当前余额'),
            matching: find.byType(LedgerGlassCard),
          )
          .first,
    );
    expect(theme.colorScheme.primary, const Color(0xFF3B6187));
    expect(card.color, const Color(0xFF6EB0E8));
  });

  testWidgets('账户视图显示余额、待补回和这个账户的流水', (tester) async {
    final session = await importedSession();
    final claim = ClaimAccountUseCase(session: session);
    await claim(
      accountId: 'acct:零钱',
      name: '微信零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 10000,
    );
    await claim(
      accountId: 'acct:小荷包',
      name: '小荷包',
      type: AccountType.savingsPouch,
      openingBalanceCents: 0,
    );
    await session.run((tx) async {
      tx.append(
        (id, now) => Borrowed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          fromAccountId: 'acct:零钱',
          toAccountId: 'acct:小荷包',
          amountCents: 30000,
          dueAt: DateTime(2026, 12, 31),
          reason: '水电',
        ),
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: AccountDetailPage(
          session: session,
          claim: claim,
          accountId: 'acct:零钱',
        ),
      ),
    );

    expect(find.text('微信零钱'), findsNWidgets(2));
    expect(find.text('当前余额'), findsOneWidget);
    expect(find.text('¥ 100.00'), findsOneWidget);
    expect(find.textContaining('校准于 2026-12-01 12:00'), findsOneWidget);

    expect(find.text('垫付与应收'), findsOneWidget);
    expect(find.text('需要补入 ¥ 300.00'), findsOneWidget);
    expect(find.text('借给「小荷包」'), findsOneWidget);
    expect(find.textContaining('到期 2026-12-31'), findsOneWidget);

    expect(find.text('这个账户的流水'), findsOneWidget);
    expect(find.text('3 笔'), findsOneWidget);
    expect(find.text('张三'), findsOneWidget);
    expect(find.text('+¥ 200.00'), findsOneWidget);

    await tester.ensureVisible(find.text('张三'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('张三'));
    await tester.pumpAndSettle();
    expect(find.text('流水详情'), findsNothing);
    expect(
      find.byKey(const ValueKey('txn-classification-button')),
      findsOneWidget,
    );
    expect(find.text('+¥ 200.00'), findsWidgets);
  });

  testWidgets('欠条的另一侧显示需要补出', (tester) async {
    final session = await importedSession();
    final claim = ClaimAccountUseCase(session: session);
    await claim(
      accountId: 'acct:零钱',
      name: '微信零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 10000,
    );
    await claim(
      accountId: 'acct:小荷包',
      name: '小荷包',
      type: AccountType.savingsPouch,
      openingBalanceCents: 0,
    );
    await session.run((tx) async {
      tx.append(
        (id, now) => Borrowed(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          fromAccountId: 'acct:零钱',
          toAccountId: 'acct:小荷包',
          amountCents: 30000,
          dueAt: DateTime(2026, 12, 31),
          reason: '水电',
        ),
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: AccountDetailPage(
          session: session,
          claim: claim,
          accountId: 'acct:小荷包',
        ),
      ),
    );

    expect(find.text('需要补出 ¥ 300.00'), findsOneWidget);
    expect(find.text('欠「微信零钱」'), findsOneWidget);
  });

  testWidgets('小荷包详情能看到外层账户转入的流水，余额不被只减不增', (tester) async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await ImportBillUseCase(session: session, decode: decodeCsvBytes)(
      bytes: utf8.encode('''
支付宝交易记录明细查询
交易时间,交易分类,交易对方,对方账号,商品说明,收/支,金额,收/付款方式,交易状态,交易订单号,商家订单号,备注
2026-11-05 12:00:00,转账,支付宝小荷包(水电),,支付宝小荷包-转入,支出,250.00,工商银行储蓄卡(5590),交易成功,20261105001,,
2026-11-05 12:10:00,餐饮美食,便利店,,买水,不计收支,20.00,支付宝小荷包(水电),交易成功,20261105002,,
'''),
      source: BillSource.alipayCsv,
      rangeStart: DateTime(2026, 11, 1),
      rangeEnd: DateTime(2026, 11, 30),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AccountDetailPage(
          session: session,
          claim: ClaimAccountUseCase(session: session),
          accountId: 'acct:支付宝小荷包(水电)',
        ),
      ),
    );

    expect(find.text('¥ 230.00'), findsOneWidget);
    expect(find.text('2 笔'), findsOneWidget);
    expect(find.textContaining('支付宝小荷包-转入'), findsOneWidget);
    expect(find.text('工商银行储蓄卡(5590)'), findsOneWidget);
  });

  testWidgets('理财账户显示净投入、累计收益与现金成本口径', (tester) async {
    final session = LedgerSession(
      store: MemoryStore(),
      clock: FixedClock(),
      idGen: SeqIdGen(),
      deviceId: 'dev',
    );
    await session.load();
    final claim = ClaimAccountUseCase(session: session);
    await claim(
      name: '零钱通',
      type: AccountType.investment,
      openingBalanceCents: 500000,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AccountDetailPage(
          session: session,
          claim: claim,
          accountId: 'acct:零钱通',
        ),
      ),
    );

    expect(find.text('理财'), findsOneWidget);
    expect(find.text('¥ 5000.00'), findsOneWidget);
    expect(find.text('净投入 ¥ 5000.00 · 累计收益 ¥ 0.00'), findsOneWidget);
    expect(find.text('现金成本口径，不是持仓市值。'), findsOneWidget);
    expect(find.text('导入账单或手动记一笔后会出现在这里。'), findsOneWidget);
  });

  testWidgets('校准保存前先提示对账，三秒后才能仍要更改', (tester) async {
    final session = await importedSession();
    final claim = ClaimAccountUseCase(session: session);
    await claim(
      accountId: 'acct:零钱',
      name: '微信零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 10000,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AccountDetailPage(
          session: session,
          claim: claim,
          accountId: 'acct:零钱',
        ),
      ),
    );

    await tester.tap(find.text('校准余额'));
    await tester.pumpAndSettle();
    expect(find.text('校准「微信零钱」'), findsOneWidget);
    expect(find.text('100.00'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), '150.00');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(find.text('先对账，再改余额'), findsOneWidget);
    expect(find.text('去对账'), findsOneWidget);
    expect(find.text('仍要更改（3 秒）'), findsOneWidget);
    final weakButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '仍要更改（3 秒）'),
    );
    expect(weakButton.onPressed, isNull);

    await tester.pump(const Duration(seconds: 3));
    expect(find.text('仍要更改'), findsOneWidget);

    await tester.tap(find.text('仍要更改'));
    await tester.pumpAndSettle();

    expect(session.view.balancesCents['acct:零钱'], 15000);
    expect(find.text('¥ 150.00'), findsOneWidget);
  });

  testWidgets('校准提示里选择去对账不会改余额', (tester) async {
    final session = await importedSession();
    final claim = ClaimAccountUseCase(session: session);
    await claim(
      accountId: 'acct:零钱',
      name: '微信零钱',
      type: AccountType.wechatWallet,
      openingBalanceCents: 10000,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AccountDetailPage(
          session: session,
          claim: claim,
          accountId: 'acct:零钱',
        ),
      ),
    );

    await tester.tap(find.text('校准余额'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '150.00');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('去对账'));
    await tester.pumpAndSettle();

    expect(find.text('先对账，再改余额'), findsNothing);
    expect(find.text('校准「微信零钱」'), findsNothing);
    expect(session.view.balancesCents['acct:零钱'], 10000);
    expect(find.text('先核对该账户的流水，确认没有漏记或错记'), findsOneWidget);
  });
}
