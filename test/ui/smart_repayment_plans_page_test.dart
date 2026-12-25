// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/smart_repayment_plans.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/smart_repayment_plan.dart';
import 'package:flowledger/ui/pages/smart_repayment_plans_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('智能还款页显示账期结果，并可从计划记还款', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );
    final opId = await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 8800,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 4),
      counterparty: '便利店',
      description: '消费',
    );
    await plans.assignExpense(
      txnId: 'manual:$opId',
      profileId: huabeiRepaymentPlanId,
    );

    await tester.pumpWidget(
      MaterialApp(home: SmartRepaymentPlansPage(session: session)),
    );
    await tester.pumpAndSettle();

    expect(find.text('智能还款计划'), findsOneWidget);
    expect(find.text('花呗'), findsOneWidget);
    expect(find.text('每月 5 日出账 · 每月 25 日还款'), findsOneWidget);
    expect(find.text('应还 ¥ 88.00'), findsOneWidget);
    expect(find.textContaining('已出账'), findsOneWidget);
    expect(find.textContaining('并冻结'), findsNothing);

    final occurrence = session.smartRepaymentPlans.occurrences.single;
    await tester.tap(
      find.byKey(ValueKey('smart-repayment-pay-${occurrence.id}')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '记还款'));
    await tester.pumpAndSettle();
    // 没有绑定实际还款流水，需要二次确认。
    expect(find.text('未绑定实际还款流水'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('smart-repayment-unbound-confirm')),
    );
    await tester.pumpAndSettle();

    // 结清后期次保留为已结清，仍可在计划页点进去看来源与还款。
    expect(session.smartRepaymentPlans.occurrences.single.isSettled, isTrue);
    expect(find.text('已结清 ¥ 88.00'), findsOneWidget);
  });

  testWidgets('未创建计划时显示空状态，停用后从列表移除', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await tester.pumpWidget(
      MaterialApp(home: SmartRepaymentPlansPage(session: session)),
    );
    await tester.pumpAndSettle();
    expect(find.text('创建计划并设置账期后，可以关联不同信用卡，分别归集消费和记录还款。'), findsOneWidget);

    await ClaimAccountUseCase(session: session)(
      name: '招商银行信用卡(4444)',
      type: AccountType.creditCard,
      openingBalanceCents: 0,
    );
    final id = await SmartRepaymentPlanUseCase(session: session)
        .configure(title: '招行卡', accountId: session.view.accounts.single.id);
    await session.reload();
    await tester.pumpWidget(
      MaterialApp(home: SmartRepaymentPlansPage(session: session)),
    );
    await tester.pumpAndSettle();
    expect(find.text('招行卡'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('smart-repayment-archive-$id')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('smart-repayment-archive-confirm')),
    );
    await tester.pumpAndSettle();
    expect(find.text('创建计划并设置账期后，可以关联不同信用卡，分别归集消费和记录还款。'), findsOneWidget);
  });

  testWidgets('新建计划可以关联已有信用卡并按账户归集', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await ClaimAccountUseCase(session: session)(
      name: '招商银行信用卡(5555)',
      type: AccountType.creditCard,
      openingBalanceCents: 0,
    );
    await tester.pumpWidget(
      MaterialApp(home: SmartRepaymentPlansPage(session: session)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('smart-repayment-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('smart-repayment-title')),
      '招行卡',
    );
    await tester.enterText(
      find.byKey(const ValueKey('smart-repayment-statement-day')),
      '4',
    );
    await tester.enterText(
      find.byKey(const ValueKey('smart-repayment-due-day')),
      '24',
    );
    await tester.tap(find.byKey(const ValueKey('smart-repayment-account')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('招商银行信用卡(5555)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final profile = session.smartRepaymentPlans.profiles.single;
    expect(profile.title, '招行卡');
    expect(profile.accountId, session.view.accounts.single.id);
    expect(find.text('关联信用卡：招商银行信用卡(5555)'), findsOneWidget);
  });

  testWidgets('还款超过剩余应还时预填超出部分并可选记溢缴或归零', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );
    final opId = await AddTxnUseCase(session: session).call(
      accountHint: '零钱',
      amountCents: 8800,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 4),
      counterparty: '便利店',
      description: '消费',
    );
    await plans.assignExpense(
      txnId: 'manual:$opId',
      profileId: huabeiRepaymentPlanId,
    );
    await tester.pumpWidget(
      MaterialApp(home: SmartRepaymentPlansPage(session: session)),
    );
    await tester.pumpAndSettle();

    final occurrence = session.smartRepaymentPlans.occurrences.single;
    await tester.tap(
      find.byKey(ValueKey('smart-repayment-pay-${occurrence.id}')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('smart-repayment-amount')),
      '100',
    );
    await tester.pumpAndSettle();

    final excessField = tester.widget<TextField>(
      find.byKey(const ValueKey('smart-repayment-excess')),
    );
    expect(excessField.controller?.text, '12.00');
    final creditChip = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('smart-repayment-overflow-credit')),
    );
    expect(creditChip.selected, isTrue);

    await tester.tap(
      find.byKey(const ValueKey('smart-repayment-overflow-zero')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '记还款'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('smart-repayment-unbound-confirm')),
    );
    await tester.pumpAndSettle();

    expect(session.smartRepaymentPlans.occurrences.single.isSettled, isTrue);
  });
}
