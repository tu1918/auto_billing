import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/widgets/monthly_recurring_sheet.dart';

import '../support/planning_test_support.dart';

void main() {
  testWidgets('展示本月周期性收支与汇总', (tester) async {
    final (session, _) = await planningSession();
    await PlanningUseCase(session: session).createRecurring(
      direction: PlanDirection.outflow,
      title: '房租',
      amountCents: 500000,
      firstDueAt: DateTime(2026, 11, 5),
      recurrence: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(builder: (context) => const Text('ready')),
        ),
      ),
    );
    final context = tester.element(find.text('ready'));
    unawaited(showMonthlyRecurringSheet(context, session: session));
    await tester.pumpAndSettle();

    expect(find.text('本月周期性收支'), findsOneWidget);
    expect(find.text('房租'), findsOneWidget);
    expect(find.textContaining('2026-11-05'), findsOneWidget);
    expect(find.textContaining('¥ 5000.00'), findsWidgets);
    expect(find.textContaining('支出'), findsWidgets);
  });

  testWidgets('没有当月周期项时显示空态', (tester) async {
    final (session, _) = await planningSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(builder: (context) => const Text('ready')),
        ),
      ),
    );
    final context = tester.element(find.text('ready'));
    unawaited(showMonthlyRecurringSheet(context, session: session));
    await tester.pumpAndSettle();

    expect(find.text('本月没有周期性收支'), findsOneWidget);
  });
}
