// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/budget.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/infra/device/unsupported_device_bridge.dart';
import 'package:flowledger/ui/pages/budget_page.dart';
import 'package:flowledger/ui/pages/settings_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('BP-01 预算页显示实际、承诺、预计和可用金额', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await BudgetUseCase(session: session).create(
      direction: PlanDirection.outflow,
      period: BudgetPeriodUnit.month,
      scope: BudgetScope.total,
      allocatedCents: 200000,
      anchorDate: DateTime(2026, 11, 1),
    );
    await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 80000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 11, 10),
    );
    final planning = PlanningUseCase(session: session);
    await planning.addFutureFlow(
      direction: PlanDirection.outflow,
      title: '已计划支出',
      amountCents: 50000,
      expectedAt: DateTime(2026, 11, 28),
      commitment: CommitmentKind.committed,
    );
    await planning.addFutureFlow(
      direction: PlanDirection.outflow,
      title: '可能支出',
      amountCents: 20000,
      expectedAt: DateTime(2026, 11, 29),
      commitment: CommitmentKind.discretionary,
    );

    await tester.pumpWidget(MaterialApp(home: BudgetPage(session: session)));
    await tester.pumpAndSettle();

    expect(find.text('预算'), findsOneWidget);
    expect(find.text('本月总支出'), findsOneWidget);
    expect(find.text('已用'), findsOneWidget);
    expect(find.text('已承诺'), findsOneWidget);
    expect(find.text('预计'), findsOneWidget);
    expect(find.text('可用'), findsOneWidget);
    expect(find.text('扣除承诺后可用'), findsOneWidget);
    expect(find.textContaining('2000.00'), findsWidgets);
    expect(find.textContaining('800.00'), findsWidgets);
    expect(find.textContaining('500.00'), findsWidgets);
    expect(find.textContaining('200.00'), findsWidgets);
    expect(find.byKey(const ValueKey('budget-add')), findsOneWidget);
  });

  testWidgets('BP-02 设置账本区显示预算入口', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            opCount: 0,
            dataDirectory: '/tmp/ledger',
            device: const UnsupportedDeviceBridge(),
            session: session,
            showAppBar: false,
          ),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('settings-budget')),
      300,
    );

    expect(find.text('预算'), findsOneWidget);
  });
}
