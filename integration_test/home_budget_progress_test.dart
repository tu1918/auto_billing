// ignore_for_file: deprecated_member_use
// iPhone 17 模拟器验收：首页预算进度可以切换看哪条预算。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/plan_budget.dart';
import 'package:flowledger/application/usecases/plan_semantics.dart';
import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/domain/model/plan_budget.dart';
import 'package:flowledger/domain/model/plan_semantics.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:integration_test/integration_test.dart';

import '../test/ui/home_page_test.dart' show pumpHome, sampleOps, sessionWith;

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 300)),
  );
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<String> _homeBudget(
  LedgerSession session, {
  required String title,
  required int amountCents,
}) async {
  final ref = await PlanBudgetUseCase(session: session).create(
    CreatePlanBudget(
      title: title,
      direction: PlanBudgetDirection.outflow,
      amountCents: amountCents,
      period: PlanBudgetPeriod(
        start: DateTime(2026, 11, 1),
        end: DateTime(2026, 11, 30),
      ),
      projection: const PlanBudgetStraightLineProjection(),
    ),
  );
  await PlanSemanticsUseCase(session: session)
      .configure(ConfigurePlanSemantics(nodeId: ref.id));
  return ref.id;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('首页预算进度可以切换看哪条预算', (tester) async {
    final session = await sessionWith(sampleOps());
    await _homeBudget(session, title: '餐饮预算', amountCents: 100000);
    await _homeBudget(session, title: '交通预算', amountCents: 50000);
    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await pumpHome(tester, session, uiPrefs: prefs);
    await _settle(tester);

    expect(find.textContaining('¥ 0.00 / ¥ 1000.00'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-budget-picker-trigger')));
    await _settle(tester);
    await tester.tap(find.byKey(const ValueKey('home-budget-option-交通预算')));
    await _settle(tester);
    expect(find.textContaining('¥ 0.00 / ¥ 500.00'), findsOneWidget);
    expect(prefs.homeBudgetRef, isNotNull);
  });
}
