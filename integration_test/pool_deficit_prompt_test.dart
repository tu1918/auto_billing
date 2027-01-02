// 资金池补回提示验收驱动：在 iPhone 17 模拟器上渲染分配页，截取补回提示弹窗
// 与生成补回目标后的分配页。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/ui/pages/rule_management_page.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

import '../test/support/planning_test_support.dart';

Future<void> settle(WidgetTester tester, {int rounds = 4, int ms = 350}) async {
  await tester.runAsync(
    () => Future<void>.delayed(Duration(milliseconds: ms)),
  );
  for (var i = 0; i < rounds; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> shot(WidgetTester tester, String name) async {
  await settle(tester, rounds: 6);
  await tester.runAsync(() async {
    final dir = Directory(
      '${(await getApplicationDocumentsDirectory()).path}/shots',
    );
    await dir.create(recursive: true);
    final ready = File('${dir.path}/$name.ready');
    final done = File('${dir.path}/$name.done');
    if (await done.exists()) await done.delete();
    if (await ready.exists()) await ready.delete();
    await ready.writeAsString('go');
    final sw = Stopwatch()..start();
    while (!await done.exists() && sw.elapsed.inSeconds < 120) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (!await done.exists()) {
      throw StateError('host did not capture screenshot: $name');
    }
    stdout.writeln('[shot] captured $name');
  });
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('资金池补回提示验收', (tester) async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 15, 12));
    await ClaimAccountUseCase(session: session)(
      name: '日常账户',
      type: AccountType.cash,
      openingBalanceCents: 500000,
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '日常账户',
      amountCents: 900000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10, 12),
    );

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: PlanRulesView(
            session: session,
            category: PlanRuleCategory.allocation,
            bottomInset: 0,
          ),
        ),
      ),
    );
    await settle(tester);
    expect(find.text('上个月支出比收入多了 ¥ 9000.00'), findsOneWidget);
    await shot(tester, '11-pool-deficit-dialog');

    await tester.tap(find.byKey(const ValueKey('pool-deficit-installment')));
    await settle(tester);
    expect(find.textContaining('存回上月超支'), findsWidgets);
    await shot(tester, '12-pool-deficit-goal');
  });
}
