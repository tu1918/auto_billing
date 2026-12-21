// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/smart_repayment_plans.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/smart_repayment_plan.dart';
import 'package:flowledger/ui/pages/party_create_page.dart';
import 'package:flowledger/ui/pages/party_management_page.dart';
import 'package:flowledger/ui/pages/smart_repayment_plans_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

Future<void> _openCreatePage(
  WidgetTester tester,
  LedgerSession session,
  void Function(String?) onResult,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                final created = await Navigator.of(context).push<String>(
                  MaterialPageRoute<String>(
                    builder: (_) => PartyCreatePage(session: session),
                  ),
                );
                onResult(created);
              },
              child: const Text('打开新增对象'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开新增对象'));
  await tester.pumpAndSettle();
}

Future<void> _pickKind(WidgetTester tester, String option) async {
  await tester.tap(find.byKey(const ValueKey('party-kind-field')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(option).last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('新增对象独立页面可以创建普通的往来对象', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    String? created;
    await _openCreatePage(tester, session, (value) => created = value);

    expect(find.text('新增对象'), findsOneWidget);
    expect(find.text('普通对象'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('party-name-field')),
      '小明',
    );
    await tester.enterText(
      find.byKey(const ValueKey('party-note-field')),
      '同事',
    );
    await tester.tap(find.byKey(const ValueKey('party-create-save')));
    await tester.pumpAndSettle();

    expect(created, '小明');
    expect(session.view.parties.byName('小明')?.note, '同事');
  });

  testWidgets('下拉选择内置债务账户创建智能还款计划并带到账期', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    String? created;
    await _openCreatePage(tester, session, (value) => created = value);

    await _pickKind(tester, '花呗');
    expect(
      find.byKey(const ValueKey('party-statement-day-field')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('party-statement-day-field')),
      '5',
    );
    await tester.enterText(
      find.byKey(const ValueKey('party-due-day-field')),
      '25',
    );
    await tester.tap(find.byKey(const ValueKey('party-create-save')));
    await tester.pumpAndSettle();

    expect(created, '花呗');
    final profile = session.smartRepaymentPlans.profileById(
      huabeiRepaymentPlanId,
    );
    expect(profile, isNotNull);
    expect(profile!.title, '花呗');
    expect(profile.statementDay, 5);
    expect(profile.dueDay, 25);
    expect(profile.builtIn, isTrue);

    // 单实例内置账户创建后不再可重复选择。
    await _openCreatePage(tester, session, (_) {});
    await tester.tap(find.byKey(const ValueKey('party-kind-field')));
    await tester.pumpAndSettle();
    expect(find.text('花呗（已创建）'), findsOneWidget);
  });

  testWidgets('创建信用卡必须填卡号后四位并按尾号区分多张卡', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    String? created;
    await _openCreatePage(tester, session, (value) => created = value);

    await _pickKind(tester, '信用卡');
    await tester.tap(find.byKey(const ValueKey('party-create-save')));
    await tester.pumpAndSettle();
    expect(find.text('请填写信用卡卡号后四位'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('party-card-last4-field')),
      '1234',
    );
    await tester.tap(find.byKey(const ValueKey('party-create-save')));
    await tester.pumpAndSettle();
    expect(created, '信用卡(1234)');

    await _openCreatePage(tester, session, (value) => created = value);
    await _pickKind(tester, '信用卡');
    await tester.enterText(
      find.byKey(const ValueKey('party-card-last4-field')),
      '5678',
    );
    await tester.tap(find.byKey(const ValueKey('party-create-save')));
    await tester.pumpAndSettle();
    expect(created, '信用卡(5678)');

    final cards = session.smartRepaymentPlans.profiles
        .where((profile) => !profile.archived)
        .toList();
    expect(cards, hasLength(2));
    expect(
      cards.map((profile) => profile.title),
      unorderedEquals(['信用卡(1234)', '信用卡(5678)']),
    );
    expect(cards.map((profile) => profile.accountId).toSet(), hasLength(2));
    for (final profile in cards) {
      expect(profile.providerId, 'bank:credit-card');
      final account = session.view.accounts
          .where((item) => item.id == profile.accountId)
          .single;
      expect(account.type, AccountType.creditCard);
      expect(account.displayName, profile.title);
    }

    // 同一尾号不能重复创建。
    await _openCreatePage(tester, session, (value) => created = value);
    await _pickKind(tester, '信用卡');
    await tester.enterText(
      find.byKey(const ValueKey('party-card-last4-field')),
      '1234',
    );
    await tester.tap(find.byKey(const ValueKey('party-create-save')));
    await tester.pumpAndSettle();
    expect(find.text('尾号 1234 的信用卡已经存在'), findsOneWidget);
    expect(
      session.smartRepaymentPlans.profiles.where((p) => !p.archived),
      hasLength(2),
    );
  });

  testWidgets('债务对象页列出智能还款计划并打开单个计划', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );
    await plans.configure(
      profileId: douyinRepaymentPlanId,
      title: '抖音月付',
      statementDay: 10,
      dueDay: 20,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PartyManagementView(session: session)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('债务对象'));
    await tester.pumpAndSettle();

    expect(find.text('花呗'), findsOneWidget);
    expect(find.text('抖音月付'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('debt-plan-$huabeiRepaymentPlanId')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SmartRepaymentPlansPage), findsOneWidget);
    expect(find.text('每月 5 日出账 · 每月 25 日还款'), findsOneWidget);
    expect(find.text('抖音月付'), findsNothing);
    expect(find.byKey(const ValueKey('smart-repayment-add')), findsNothing);
  });
}
