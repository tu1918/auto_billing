import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/account_prefs.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/infra/store/account_prefs_store.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/app_defaults_card.dart';
import 'package:flowledger/ui/widgets/background_keep_alive_card.dart';

import 'fake_device_bridge.dart';

final t0 = DateTime(2026, 11, 15, 10);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> sessionWithBank() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  await session.run((tx) async {
    tx.append(
      (id, now) => AccountClaimed(
        id: id,
        deviceId: tx.deviceId,
        recordedAt: now,
        accountId: 'acct:招商银行',
        name: '招商银行',
        type: AccountType.bankCard,
        openingBalanceCents: 0,
      ),
    );
  });
  return session;
}

void main() {
  testWidgets('设置里可以给应用选默认账户并重跑派生', (tester) async {
    final session = await sessionWithBank();
    final store = MemoryAccountPrefsStore();
    final prefs = AccountPrefsUseCase(store: store);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(children: [
            AppDefaultsCard(session: session, prefs: prefs),
          ]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('按应用设置默认账户'));
    await tester.pumpAndSettle();

    expect(find.text('微信支付'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('app-default-wechat')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('招商银行'));
    await tester.pumpAndSettle();

    expect((await prefs.loadAppDefaults())['wechat'], 'acct:招商银行');
    expect(session.config.appDefaultAccounts['wechat'], 'acct:招商银行');
    expect(find.text('招商银行'), findsOneWidget);
  });

  testWidgets('卡片标题与同组折叠卡对齐', (tester) async {
    final session = await sessionWithBank();
    final prefs = AccountPrefsUseCase(store: MemoryAccountPrefsStore());

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            children: [
              BackgroundKeepAliveCard(bridge: FakeDeviceBridge()),
              const SizedBox(height: 12),
              AppDefaultsCard(session: session, prefs: prefs),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.text('按应用设置默认账户')).dx,
      tester.getTopLeft(find.text('保持自动记账运行')).dx,
    );
  });
}
