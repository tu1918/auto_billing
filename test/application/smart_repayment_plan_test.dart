import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/claim_account.dart';
import 'package:flowledger/application/usecases/smart_repayment_plans.dart';
import 'package:flowledger/domain/derivation_config.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/model/op.dart';
import 'package:flowledger/domain/model/smart_repayment_plan.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/planning_test_support.dart';

DateTime _day(int year, int month, int day) => DateTime(year, month, day);

Future<String> _expense(
  LedgerSession session,
  DateTime occurredAt,
  int amountCents,
) async {
  final id = await AddTxnUseCase(session: session).call(
    accountHint: '零钱',
    amountCents: amountCents,
    flow: FlowKind.expense,
    direction: Direction.outflow,
    occurredAt: occurredAt,
    counterparty: '测试商户',
    description: '消费',
  );
  return 'manual:$id';
}

void main() {
  test('默认出账日当天归下期，规则表可以切换或注册银行规则', () {
    final registry = const StatementCutoffRegistry();
    final defaultRule = registry.require(defaultStatementCutoffRuleId);
    final currentRule = registry.require(currentCycleStatementCutoffRuleId);

    expect(
      defaultRule.statementDateFor(_day(2026, 12, 5), 5),
      _day(2027, 1, 5),
    );
    expect(
      currentRule.statementDateFor(_day(2026, 12, 5), 5),
      _day(2026, 12, 5),
    );
    expect(
      defaultRule.statementDateFor(_day(2026, 12, 6), 31),
      _day(2026, 12, 31),
    );
  });

  test('消费按冻结账期归集，日历最多出现当期和下期，零预算不生成', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );

    final november = await _expense(session, _day(2026, 11, 4), 10000);
    final onBoundary = await _expense(session, _day(2026, 12, 5), 20000);
    final afterBoundary = await _expense(session, _day(2026, 12, 6), 30000);
    await plans.assignExpense(
      txnId: november,
      profileId: huabeiRepaymentPlanId,
    );
    await plans.assignExpense(
      txnId: onBoundary,
      profileId: huabeiRepaymentPlanId,
    );
    await plans.assignExpense(
      txnId: afterBoundary,
      profileId: huabeiRepaymentPlanId,
    );

    final occurrences = session.smartRepaymentPlans.occurrences
        .where((item) => item.profileId == huabeiRepaymentPlanId)
        .toList();
    expect(occurrences, hasLength(2));
    expect(occurrences.first.statementDate, _day(2026, 11, 5));
    expect(occurrences.first.dueDate, _day(2026, 11, 25));
    expect(occurrences.first.totalCents, 10000);
    expect(occurrences.first.state, SmartRepaymentOccurrenceState.overdue);
    expect(occurrences.last.statementDate, _day(2027, 1, 5));
    expect(occurrences.last.dueDate, _day(2027, 1, 25));
    expect(occurrences.last.totalCents, 50000);
    expect(session.view.balancesCents[huabeiPlanAccountId], -60000);

    // 配置默认出账日规则时，12 月 5 日当天的消费已经进入下一期。
    expect(occurrences.last.chargeTxnIds, contains(onBoundary));
    expect(occurrences.last.chargeTxnIds, contains(afterBoundary));
    expect(occurrences.first.chargeTxnIds, [november]);
  });

  test('计划数量不做全局截断，账款结清后只隐藏零预算期次', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: douyinRepaymentPlanId,
      title: '抖音月付',
      statementDay: 5,
      dueDay: 25,
    );
    for (final entry in [
      (_day(2026, 10, 4), 1000),
      (_day(2026, 11, 4), 2000),
      (_day(2026, 12, 4), 3000),
    ]) {
      final txnId = await _expense(session, entry.$1, entry.$2);
      await plans.assignExpense(txnId: txnId, profileId: douyinRepaymentPlanId);
    }

    var occurrences = session.smartRepaymentPlans.occurrences
        .where((item) => item.profileId == douyinRepaymentPlanId)
        .toList();
    expect(occurrences.map((item) => item.totalCents), [1000, 2000, 3000]);

    await plans.recordRepayment(
      occurrenceId: occurrences.first.id,
      amountCents: 1000,
      occurredOn: _day(2026, 12, 10),
    );
    occurrences = session.smartRepaymentPlans.occurrences
        .where((item) => item.profileId == douyinRepaymentPlanId)
        .toList();
    expect(occurrences.map((item) => item.totalCents), [2000, 3000]);
    expect(
      session.evidence.decisions.whereType<SmartRepaymentRecorded>(),
      hasLength(1),
    );

    final recorded = session.evidence.decisions
        .whereType<SmartRepaymentRecorded>()
        .single;
    expect(Op.fromJson(recorded.toJson()).toJson(), recorded.toJson());
  });

  test('内置计划即使没有账户功能也始终可选，配置操作可往返存储', () async {
    final (session, _) = await planningSession();
    expect(
      session.smartRepaymentPlans.profiles.map((item) => item.title),
      containsAll(['花呗', '抖音月付', '京东白条', '信用卡']),
    );
    final plans = SmartRepaymentPlanUseCase(session: session);
    final id = await plans.configure(
      title: '招商银行信用卡',
      statementDay: 18,
      dueDay: 8,
      handlerId: currentCycleStatementCutoffRuleId,
    );
    final profile = session.smartRepaymentPlans.profileById(id)!;
    expect(profile.statementDay, 18);
    expect(profile.dueDay, 8);
    expect(profile.handlerId, currentCycleStatementCutoffRuleId);

    final configured = session.evidence.decisions
        .whereType<SmartRepaymentPlanConfigured>()
        .single;
    expect(Op.fromJson(configured.toJson()).toJson(), configured.toJson());
  });

  test('关闭资金账户功能后仍可把消费归入智能还款计划', () async {
    final (session, _) = await planningSession(
      now: DateTime(2026, 12, 10, 12),
      config: const DerivationConfig(accountTrackingEnabled: false),
    );
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );
    final txnId = await _expense(session, _day(2026, 12, 4), 8800);
    await plans.assignExpense(txnId: txnId, profileId: huabeiRepaymentPlanId);

    final occurrence = session.smartRepaymentPlans.occurrences.single;
    expect(occurrence.title, '花呗');
    expect(occurrence.remainingCents, 8800);
  });

  test('账户功能开启时可直接把消费记入尚未建号的负债计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    final txnId = await AddTxnUseCase(session: session)(
      accountHint: null,
      amountCents: 6600,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 4),
      description: '消费',
      smartRepaymentPlanId: huabeiRepaymentPlanId,
    );
    await SmartRepaymentPlanUseCase(
      session: session,
    ).assignExpense(txnId: 'manual:$txnId', profileId: huabeiRepaymentPlanId);

    final txn = session.view.txnsOf().single;
    expect(txn.accountId, huabeiPlanAccountId);
    expect(txn.accountKind, AccountKind.debt);
    expect(session.smartRepaymentPlans.occurrences.single.remainingCents, 6600);
    expect(session.view.balancesCents[huabeiPlanAccountId], -6600);
  });

  test('从资金账户还款时计划与底层账户余额同时结清', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await ClaimAccountUseCase(session: session)(
      name: '银行卡',
      type: AccountType.bankCard,
      openingBalanceCents: 100000,
    );
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );
    final txnId = await _expense(session, _day(2026, 12, 4), 8800);
    await plans.assignExpense(txnId: txnId, profileId: huabeiRepaymentPlanId);
    final occurrence = session.smartRepaymentPlans.occurrences.single;
    expect(session.view.balancesCents[huabeiPlanAccountId], -8800);

    await plans.recordRepayment(
      occurrenceId: occurrence.id,
      amountCents: 8800,
      fundingAccountId: 'acct:银行卡',
    );

    expect(session.smartRepaymentPlans.occurrences, isEmpty);
    expect(session.view.balancesCents['acct:银行卡'], 91200);
    expect(session.view.balancesCents[huabeiPlanAccountId], 0);
  });
}
