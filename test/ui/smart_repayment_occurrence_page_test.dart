// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/smart_repayment_plans.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/smart_repayment_plan.dart';
import 'package:flowledger/ui/pages/smart_repayment_occurrence_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

DateTime _day(int year, int month, int day) => DateTime(year, month, day);

Future<String> _expense(
  dynamic session,
  DateTime occurredAt,
  int amountCents,
) async {
  final id = await AddTxnUseCase(session: session).call(
    accountHint: '零钱',
    amountCents: amountCents,
    flow: FlowKind.expense,
    direction: Direction.outflow,
    occurredAt: occurredAt,
    counterparty: '便利店',
    description: '消费',
  );
  return 'manual:$id';
}

void main() {
  testWidgets('期次详情展示消费来源、还款流水与影响区间，并可手动改期', (
    tester,
  ) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );
    final past = await _expense(session, _day(2026, 11, 20), 12000);
    final current = await _expense(session, _day(2026, 12, 8), 3000);
    await plans.assignExpense(txnId: past, profileId: huabeiRepaymentPlanId);
    await plans.assignExpense(
      txnId: current,
      profileId: huabeiRepaymentPlanId,
    );
    final occurrences = session.smartRepaymentPlans.occurrences;
    final pastOccurrence = occurrences.first;
    await plans.recordRepayment(
      occurrenceId: pastOccurrence.id,
      amountCents: 12000,
      occurredOn: _day(2026, 12, 9),
    );
    final settledId = session.smartRepaymentPlans.occurrences.first.id;

    await tester.pumpWidget(
      MaterialApp(
        home: SmartRepaymentOccurrencePage(
          session: session,
          occurrenceId: settledId,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 头部：剩余 0、已结清、影响区间止于实际结清日。
    expect(find.text('¥ 0.00'), findsOneWidget);
    expect(find.textContaining('已结清'), findsWidgets);
    expect(
      find.textContaining('影响区间 2026-11-20 – 2026-12-09'),
      findsOneWidget,
    );

    // 消费来源与还款记录都列出来。
    expect(find.text('消费来源'), findsOneWidget);
    expect(find.text('还款记录'), findsOneWidget);
    expect(find.text('还款 ¥ 120.00'), findsOneWidget);
    // 没关联资金账户的还款只记计划冲减。
    expect(find.textContaining('未关联资金账户'), findsOneWidget);

    // 手动改期：把历史消费挪到 1 月账期。
    await tester.tap(find.byKey(ValueKey('occurrence-move-$past')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('charge-move-2027-01-05T00:00:00.000')));
    await tester.pumpAndSettle();

    final moved = session.smartRepaymentPlans.occurrences;
    expect(moved, hasLength(1));
    expect(moved.single.statementDate, _day(2027, 1, 5));
    expect(moved.single.totalCents, 15000);
    expect(moved.single.paidCents, 12000);
  });
}
