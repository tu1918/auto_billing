import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/application/usecases/add_txn.dart';
import 'package:flowledger/application/usecases/advances.dart';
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
    // 结清的期次保留在视图里（日历要画影响区间），状态是已结清。
    expect(occurrences.map((item) => item.totalCents), [1000, 2000, 3000]);
    final settled = occurrences.first;
    expect(settled.isSettled, isTrue);
    expect(settled.settledAt, _day(2026, 12, 10));
    expect(settled.impactStart, _day(2026, 10, 4));
    expect(settled.expectedSettleDate, _day(2026, 12, 10));
    expect(settled.payments.single.amountCents, 1000);
    expect(
      session.evidence.decisions.whereType<SmartRepaymentRecorded>(),
      hasLength(1),
    );

    final recorded = session.evidence.decisions
        .whereType<SmartRepaymentRecorded>()
        .single;
    expect(Op.fromJson(recorded.toJson()).toJson(), recorded.toJson());
  });

  test('未创建的内置身份不预铺列表，配置操作可往返存储', () async {
    final (session, _) = await planningSession();
    expect(session.smartRepaymentPlans.profiles, isEmpty);
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(profileId: huabeiRepaymentPlanId, title: '花呗');
    expect(session.smartRepaymentPlans.profiles.single.title, '花呗');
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
        .last;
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
    await SmartRepaymentPlanUseCase(session: session)
        .configure(profileId: huabeiRepaymentPlanId, title: '花呗');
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

    // 结清后计划期次保留为已结清，影响区间止于实际结清日。
    final settled = session.smartRepaymentPlans.occurrences.single;
    expect(settled.isSettled, isTrue);
    expect(settled.expectedSettleDate, _day(2026, 12, 10));
    expect(session.view.balancesCents['acct:银行卡'], 91200);
    expect(session.view.balancesCents[huabeiPlanAccountId], 0);
  });

  test('不同信用卡创建计划后按各自账户分开归集', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await ClaimAccountUseCase(session: session)(
      name: '招商银行信用卡(1111)',
      type: AccountType.creditCard,
      openingBalanceCents: 0,
    );
    await ClaimAccountUseCase(session: session)(
      name: '工商银行信用卡(2222)',
      type: AccountType.creditCard,
      openingBalanceCents: 0,
    );
    final accounts = {
      for (final account in session.view.accounts)
        account.displayName: account.id,
    };
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      title: '招行卡',
      statementDay: 4,
      dueDay: 24,
      accountId: accounts['招商银行信用卡(1111)'],
    );
    await plans.configure(
      title: '工行卡',
      statementDay: 8,
      dueDay: 28,
      accountId: accounts['工商银行信用卡(2222)'],
    );
    await AddTxnUseCase(session: session)(
      accountHint: '招商银行信用卡(1111)',
      amountCents: 1100,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: _day(2026, 12, 2),
    );
    await AddTxnUseCase(session: session)(
      accountHint: '工商银行信用卡(2222)',
      amountCents: 2200,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: _day(2026, 12, 6),
    );

    final occurrences = session.smartRepaymentPlans.occurrences;
    expect(
      occurrences.map((item) => item.title),
      unorderedEquals(['招行卡', '工行卡']),
    );
    expect(
      occurrences.map((item) => item.totalCents),
      containsAll([1100, 2200]),
    );
    expect(occurrences.map((item) => item.accountId).toSet().length, 2);
  });

  test('停用计划后不再出现在列表，账户可重新建计划', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    await ClaimAccountUseCase(session: session)(
      name: '招商银行信用卡(3333)',
      type: AccountType.creditCard,
      openingBalanceCents: 0,
    );
    final accountId = session.view.accounts.single.id;
    final plans = SmartRepaymentPlanUseCase(session: session);
    final id = await plans.configure(title: '招行卡', accountId: accountId);
    await plans.archive(id);
    expect(
      session.smartRepaymentPlans.profiles.where((item) => !item.archived),
      isEmpty,
    );
    final recreated = await plans.configure(title: '招行卡', accountId: accountId);
    expect(recreated, isNot(id));
    expect(session.smartRepaymentPlans.profileById(recreated), isNotNull);
  });

  test('历史消费按交易时间自动归期，手动改期可纠正并恢复', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );
    // 上一期（11 月账期）的历史消费，今天补绑进来仍落在 11 月那期。
    final past = await _expense(session, _day(2026, 11, 20), 12000);
    final current = await _expense(session, _day(2026, 12, 8), 3000);
    await plans.assignExpense(txnId: past, profileId: huabeiRepaymentPlanId);
    await plans.assignExpense(txnId: current, profileId: huabeiRepaymentPlanId);

    var occurrences = session.smartRepaymentPlans.occurrences
        .where((item) => item.profileId == huabeiRepaymentPlanId)
        .toList();
    expect(occurrences, hasLength(2));
    expect(occurrences.first.statementDate, _day(2026, 12, 5));
    expect(occurrences.first.chargeTxnIds, [past]);
    expect(occurrences.first.impactStart, _day(2026, 11, 20));
    expect(occurrences.last.statementDate, _day(2027, 1, 5));

    // 上一期其实已经还清：记一笔还款后该期结清，影响区间止于结清日。
    await plans.recordRepayment(
      occurrenceId: occurrences.first.id,
      amountCents: 12000,
      occurredOn: _day(2026, 12, 9),
    );
    occurrences = session.smartRepaymentPlans.occurrences
        .where((item) => item.profileId == huabeiRepaymentPlanId)
        .toList();
    expect(occurrences.first.isSettled, isTrue);
    expect(occurrences.first.expectedSettleDate, _day(2026, 12, 9));

    // 发现记错期：把这笔消费手动改到 1 月账期。
    await plans.moveCharge(
      txnId: past,
      profileId: huabeiRepaymentPlanId,
      statementDate: _day(2027, 1, 5),
    );
    occurrences = session.smartRepaymentPlans.occurrences
        .where((item) => item.profileId == huabeiRepaymentPlanId)
        .toList();
    expect(occurrences, hasLength(1));
    expect(occurrences.single.statementDate, _day(2027, 1, 5));
    expect(occurrences.single.totalCents, 15000);
    expect(occurrences.single.paidCents, 12000);
    expect(occurrences.single.impactStart, _day(2026, 11, 20));

    // 恢复自动归期后回到按交易时间分期。
    await plans.moveCharge(
      txnId: past,
      profileId: huabeiRepaymentPlanId,
      statementDate: null,
    );
    occurrences = session.smartRepaymentPlans.occurrences
        .where((item) => item.profileId == huabeiRepaymentPlanId)
        .toList();
    expect(occurrences, hasLength(2));
    expect(occurrences.first.chargeTxnIds, [past]);
    expect(occurrences.first.isSettled, isTrue);
  });

  test('还款记录带资金转移腿，详情页可把两侧流水对上', () async {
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
    final txnId = await _expense(session, _day(2026, 12, 8), 8800);
    await plans.assignExpense(txnId: txnId, profileId: huabeiRepaymentPlanId);
    final occurrence = session.smartRepaymentPlans.occurrences.single;
    await plans.recordRepayment(
      occurrenceId: occurrence.id,
      amountCents: 5000,
      fundingAccountId: 'acct:银行卡',
      occurredOn: _day(2026, 12, 11),
    );

    final updated = session.smartRepaymentPlans.occurrences.single;
    final payment = updated.payments.single;
    expect(payment.amountCents, 5000);
    // 记还款选日期时统一落在当天中午。
    expect(payment.occurredOn, DateTime(2026, 12, 11, 12));
    expect(payment.transferId, isNotNull);
    // 资金池侧流出腿与负债侧流入腿都在流水里。
    final ids = session.view.txnsOf().map((txn) => txn.id).toSet();
    expect(ids, contains('transfer:${payment.transferId}:out'));
    expect(ids, contains('transfer:${payment.transferId}:in'));
  });

  test('关闭资金账户功能时，支出标记待收后再归入还款计划仍两笔并存', () async {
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
    // 关闭账户功能时流水没有账户，归入还款计划后才补到负债账户。
    final opId = await AddTxnUseCase(session: session)(
      accountHint: null,
      amountCents: 30000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: _day(2026, 12, 6),
      description: '垫付',
    );
    final txnId = 'manual:$opId';
    await AdvanceUseCase(session: session).markReimbursable(
      txnId: txnId,
      externalParty: '同事',
      settleToOrigin: false,
    );
    var txn = session.view.txnsOf().firstWhere((item) => item.id == txnId);
    expect(txn.advanceRole, AdvanceRole.origin);
    expect(session.view.borrows.single.isExternalReceivable, isTrue);

    await plans.assignExpense(txnId: txnId, profileId: huabeiRepaymentPlanId);

    txn = session.view.txnsOf().firstWhere((item) => item.id == txnId);
    // 待收关联没被账户搬迁断开：流水仍是垫付原支出，欠条继续等收回。
    expect(txn.advanceId, isNotNull);
    expect(txn.advanceRole, AdvanceRole.origin);
    final borrow = session.view.borrows.single;
    expect(borrow.originMissing, isFalse);
    expect(borrow.outstandingCents, 30000);
    // 待还也在：这笔消费同时进了花呗账单。
    final occurrence = session.smartRepaymentPlans.occurrences.firstWhere(
      (item) => item.profileId == huabeiRepaymentPlanId,
    );
    expect(occurrence.chargeTxnIds, contains(txnId));
    expect(occurrence.totalCents, 30000);
  });

  test('支出先归入智能还款计划再标记待收，同样两笔往来同时保留', () async {
    final (session, _) = await planningSession(now: DateTime(2026, 12, 10, 12));
    final plans = SmartRepaymentPlanUseCase(session: session);
    await plans.configure(
      profileId: huabeiRepaymentPlanId,
      title: '花呗',
      statementDay: 5,
      dueDay: 25,
    );
    final txnId = await _expense(session, _day(2026, 12, 6), 20000);
    await plans.assignExpense(txnId: txnId, profileId: huabeiRepaymentPlanId);
    await AdvanceUseCase(session: session).markReimbursable(
      txnId: txnId,
      externalParty: '同事',
      settleToOrigin: false,
    );

    final txn = session.view.txnsOf().firstWhere((item) => item.id == txnId);
    expect(txn.advanceRole, AdvanceRole.origin);
    expect(session.view.borrows.single.outstandingCents, 20000);
    final occurrence = session.smartRepaymentPlans.occurrences.firstWhere(
      (item) => item.profileId == huabeiRepaymentPlanId,
    );
    expect(occurrence.chargeTxnIds, contains(txnId));
    expect(occurrence.totalCents, 20000);
  });

  test('记还款可以记溢缴：期次按剩余冲减，超额留在信用账户', () async {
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

    await plans.recordRepayment(
      occurrenceId: occurrence.id,
      amountCents: 8800,
      transferAmountCents: 10800,
      fundingAccountId: 'acct:银行卡',
    );

    expect(session.smartRepaymentPlans.occurrences.single.isSettled, isTrue);
    expect(session.view.balancesCents['acct:银行卡'], 89200);
    // 多还的 20 元留在信用账户，作为溢缴款资产。
    expect(session.view.balancesCents[huabeiPlanAccountId], 2000);
    expect(session.view.creditBalanceAssetsCents, 2000);
  });

  test('绑定已有还款流水记还款：流水改成转移并按剩余冲减期次', () async {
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
    final chargeId = await _expense(session, _day(2026, 12, 4), 8800);
    await plans.assignExpense(
      txnId: chargeId,
      profileId: huabeiRepaymentPlanId,
    );
    final repayOpId = await AddTxnUseCase(session: session).call(
      accountHint: '银行卡',
      amountCents: 10000,
      flow: FlowKind.expense,
      direction: Direction.outflow,
      occurredAt: DateTime(2026, 12, 10, 14),
      counterparty: '花呗还款',
      description: '还款',
    );
    final repayTxnId = 'manual:$repayOpId';

    await plans.recordLinkedTxnRepayment(
      profileId: huabeiRepaymentPlanId,
      txnId: repayTxnId,
      amountCents: 8800,
    );

    final occurrence = session.smartRepaymentPlans.occurrences.single;
    expect(occurrence.isSettled, isTrue);
    expect(occurrence.payments.single.transferId, repayTxnId);
    final linked = session.view.txnsOf().firstWhere(
      (item) => item.id == repayTxnId,
    );
    expect(linked.flow, FlowKind.transfer);
    expect(session.view.balancesCents['acct:银行卡'], 90000);
    expect(session.view.balancesCents[huabeiPlanAccountId], 1200);
  });
}
