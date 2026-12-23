import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_semantics.dart';
import '../../domain/model/repayment_method.dart';
import '../../domain/model/smart_repayment_plan.dart';
import '../session/ledger_session.dart';
import 'advances.dart';
import 'edit_txn.dart';
import 'plan_funding.dart';
import 'smart_repayment_plans.dart';

/// 待入账核销的方向：收入核销待收，支出核销待还。
enum WriteOffDirection { receivable, payable }

/// 一笔待入账可以核销的对象：一条未结的待收 / 待还欠条、一个计划期次 /
/// 待收待还节点，或一个信贷产品。
sealed class WriteOffTarget {
  const WriteOffTarget();

  String get id;
  String get title;
  int get outstandingCents;

  /// 这个对象支持的还款方式。金额等于未结金额时直接核销，不看这里。
  List<RepaymentMethod> get methods;
}

/// 往来对象名下的一笔未结欠条。
final class WriteOffBorrowTarget extends WriteOffTarget {
  const WriteOffBorrowTarget({required this.borrow, required this.receivable});

  final Borrow borrow;
  final bool receivable;

  @override
  String get id => borrow.id;

  @override
  String get title {
    final party = borrow.externalParty?.trim() ?? '';
    if (party.isNotEmpty) return party;
    final reason = borrow.reason.trim();
    return reason.isEmpty ? (receivable ? '待收对象' : '待还对象') : reason;
  }

  @override
  int get outstandingCents => borrow.outstandingCents;

  /// 往来对象没有信贷产品的账单分期：待收只能记收回；待还支持部分还款，
  /// 也可以把剩余欠款排成对象名下的还款排期（分期）。
  @override
  List<RepaymentMethod> get methods => receivable
      ? const [RepaymentMethod.partial]
      : const [RepaymentMethod.partial, RepaymentMethod.installment];
}

/// 一个还有未结期次的信贷产品（智能还款计划）。
final class WriteOffCreditProductTarget extends WriteOffTarget {
  const WriteOffCreditProductTarget({
    required this.profile,
    required this.outstandingCents,
    required this.openOccurrences,
  });

  final SmartRepaymentPlanProfile profile;
  @override
  final int outstandingCents;
  final int openOccurrences;

  @override
  String get id => profile.id;

  @override
  String get title => profile.title;

  @override
  List<RepaymentMethod> get methods => creditProductRepaymentMethods(profile);
}

/// 计划层的一笔待收 / 待付：收入 / 支出计划、周期期次或待收待还节点。
///
/// 核销到计划节点只写计划结算记录（[PlanFundingUseCase.setExistingTxnPlan]），
/// 不改流水方向、金额与账户余额。
final class WriteOffPlanTarget extends WriteOffTarget {
  const WriteOffPlanTarget({
    required this.node,
    required this.outstandingCents,
    required this.isRecurring,
  });

  final PlanBudgetNode node;

  /// 还没被结算的剩余金额。
  @override
  final int outstandingCents;

  /// 由周期规则生成的期次。
  final bool isRecurring;

  @override
  String get id => node.id;

  @override
  String get title => node.title;

  /// 计划节点按金额核销：可以小于未结金额，超出会拒绝。
  @override
  List<RepaymentMethod> get methods => const [RepaymentMethod.partial];
}

/// 当前可以核销的对象。待收列计划层的待收与对外待收欠条；待还列计划层的
/// 当前可以核销的对象。待收列计划层的待收与对外待收欠条；待还列计划层的
/// 待付、未结的信贷产品与对外借入。
List<WriteOffTarget> writeOffTargets(
  LedgerSession session, {
  required WriteOffDirection direction,
}) {
  if (direction == WriteOffDirection.receivable) {
    final borrows = [
      for (final borrow in session.view.borrows)
        if (borrow.isExternalReceivable &&
            !borrow.cancelled &&
            borrow.outstandingCents > 0)
          borrow,
    ]..sort(_byBorrowedAtDesc);
    return [
      ..._planTargets(session, receivable: true),
      for (final borrow in borrows)
        WriteOffBorrowTarget(borrow: borrow, receivable: true),
    ];
  }

  final plans = session.smartRepaymentPlans;
  final products = <WriteOffCreditProductTarget>[];
  for (final profile in plans.profiles) {
    if (profile.archived) continue;
    if (profile.direction != SmartRepaymentDirection.payable) continue;
    final open = plans
        .occurrencesOf(profile.id)
        .where((item) => !item.isSettled)
        .toList();
    final remaining = open.fold<int>(
      0,
      (sum, item) => sum + item.remainingCents,
    );
    if (remaining <= 0) continue;
    products.add(
      WriteOffCreditProductTarget(
        profile: profile,
        outstandingCents: remaining,
        openOccurrences: open.length,
      ),
    );
  }
  products.sort((a, b) => a.title.compareTo(b.title));

  final borrows = [
    for (final borrow in session.view.borrows)
      if (borrow.isPayable && !borrow.cancelled && borrow.outstandingCents > 0)
        borrow,
  ]..sort(_byBorrowedAtDesc);

  return [
    ..._planTargets(session, receivable: false),
    ...products,
    for (final borrow in borrows)
      WriteOffBorrowTarget(borrow: borrow, receivable: false),
  ];
}

/// 计划层里可以核销的待收 / 待付对象。
///
/// 只列 `usage = detail`（一笔待收 / 待支出，含周期期次）与 `usage = due`
/// （待收待还）；预算额度、攒钱目标与子计划不是可以核销的具体一笔。
/// 未开始的期次只留每条规则最近的一期：规则会物化到一年后，全铺出来会
/// 刷一长串同名对象。
List<WriteOffPlanTarget> _planTargets(
  LedgerSession session, {
  required bool receivable,
}) {
  final direction = receivable
      ? PlanBudgetDirection.inflow
      : PlanBudgetDirection.outflow;
  final closed = session.planBudgetLifecycleOn(session.now).closedNodeIds;
  final funding = session.planFunding;
  final projection = session.projectionQueries;
  final today = planBudgetDay(session.now);
  final ruleByNode = <String, String>{
    for (final entry in session.planRecurrences.occurrences.entries)
      for (final occurrence in entry.value) occurrence.nodeId: entry.key,
  };
  final candidates = <WriteOffPlanTarget>[];
  for (final node in session.planBudgetView.nodes) {
    if (closed.contains(node.id)) continue;
    if (node.direction != direction) continue;
    final usage = session.planSemantics.of(node.id)?.usage;
    if (usage != PlanUsage.detail && usage != PlanUsage.due) continue;
    final net = funding.netSettledByNode(node.id);
    final inflow = node.direction == PlanBudgetDirection.inflow;
    final amount = inflow
        ? node.amountCents - (net < 0 ? net : 0)
        : node.amountCents + projection.effectiveReceivedCentsOf(node.id);
    final settled = inflow
        ? (net > 0 ? net : 0)
        : projection.effectivePaidCentsOf(node.id);
    final remaining = amount - settled;
    if (remaining <= 0) continue;
    candidates.add(
      WriteOffPlanTarget(
        node: node,
        outstandingCents: remaining,
        isRecurring: ruleByNode.containsKey(node.id),
      ),
    );
  }
  candidates.sort((a, b) {
    final byStart = a.node.period.start.compareTo(b.node.period.start);
    return byStart != 0 ? byStart : a.id.compareTo(b.id);
  });
  final upcomingStartByRule = <String, DateTime>{};
  final targets = <WriteOffPlanTarget>[];
  for (final target in candidates) {
    final start = target.node.period.start;
    if (start.isAfter(today)) {
      final ruleId = ruleByNode[target.node.id];
      if (ruleId != null) {
        if (upcomingStartByRule.containsKey(ruleId)) continue;
        upcomingStartByRule[ruleId] = start;
      }
    }
    targets.add(target);
  }
  return targets;
}

int _byBorrowedAtDesc(Borrow a, Borrow b) {
  final byTime = b.borrowedAt.compareTo(a.borrowedAt);
  return byTime != 0 ? byTime : a.id.compareTo(b.id);
}

/// 把一条已落账的流水核销到选中的对象上。
///
/// 流水金额与方向由调用方先固定并校验：
/// - 待收只按未收余额封顶记收回，超出 / 不足留给对象页手动结清；
/// - 待还按未结金额核销，金额小于欠款时由 [method] 决定只是部分还款，
///   还是先核销本次金额、再把剩余欠款在对象名下排期（分期由界面另写排期）。
Future<void> applyTxnWriteOff({
  required LedgerSession session,
  required String txnId,
  required WriteOffTarget target,
  required int amountCents,
  RepaymentMethod method = RepaymentMethod.partial,
}) async {
  if (amountCents <= 0) throw ArgumentError('核销金额需要大于 0');
  if (!target.methods.contains(method)) {
    throw ArgumentError('这个对象不支持${method.label}');
  }
  final txn = session.view
      .txnsOf()
      .where((item) => item.id == txnId)
      .firstOrNull;
  if (txn == null) throw ArgumentError('流水不存在');

  switch (target) {
    case WriteOffBorrowTarget(:final borrow, :final receivable):
      final expected = receivable ? Direction.inflow : Direction.outflow;
      if (txn.direction != expected) {
        throw ArgumentError(receivable ? '收回只能核销收入流水' : '还款只能核销支出流水');
      }
      final outstanding = borrow.outstandingCents;
      if (outstanding <= 0) throw ArgumentError('这笔往来已经结清');
      final applied = receivable && amountCents > outstanding
          ? outstanding
          : amountCents;
      if (applied > outstanding) {
        throw ArgumentError('超出未结金额 ¥ ${Money(outstanding)}');
      }
      await AdvanceUseCase(session: session)
          .settle(borrowId: borrow.id, amountCents: applied, txnId: txnId);
    case WriteOffCreditProductTarget(:final profile):
      if (txn.direction != Direction.outflow) {
        throw ArgumentError('还款只能核销支出流水');
      }
      if (amountCents > target.outstandingCents) {
        throw ArgumentError('超出未结金额 ¥ ${Money(target.outstandingCents)}');
      }
      await _settleCreditProduct(
        session: session,
        profile: profile,
        txn: txn,
        amountCents: amountCents,
      );
    case WriteOffPlanTarget(:final node):
      final expected = node.direction == PlanBudgetDirection.inflow
          ? Direction.inflow
          : Direction.outflow;
      if (txn.direction != expected) {
        throw ArgumentError(
          expected == Direction.inflow ? '收回只能核销收入流水' : '付款只能核销支出流水',
        );
      }
      // 待收按未收余额封顶：多出来的钱留在收入流水里，不算这笔待收。
      final applied =
          expected == Direction.inflow && amountCents > target.outstandingCents
          ? target.outstandingCents
          : amountCents;
      if (applied > target.outstandingCents) {
        throw ArgumentError('超出未结金额 ¥ ${Money(target.outstandingCents)}');
      }
      await PlanFundingUseCase(
        session: session,
      ).setExistingTxnPlan(txnId: txnId, nodeId: node.id, amountCents: applied);
  }
}

/// 支出流水核销到信贷产品：把流水改成还到该产品的钱，再记到计划期次上。
///
/// 有资金来源账户时改成「资金账户 → 负债账户」的资金转移，让账户余额和
/// 待还同时成立；没有账户时只把流水改为不计入，避免这笔钱继续算成消费。
Future<void> _settleCreditProduct({
  required LedgerSession session,
  required SmartRepaymentPlanProfile profile,
  required Txn txn,
  required int amountCents,
}) async {
  final accountId = txn.accountId;
  if (accountId == profile.accountId) {
    throw ArgumentError('这笔流水记在该信贷产品的账户上，不能核销它自己的待还');
  }
  final edit = EditTxnUseCase(session: session);
  final canTransfer =
      accountId != null &&
      accountId.isNotEmpty &&
      session.view.accounts.any((account) => account.id == accountId);
  if (canTransfer) {
    await edit(
      txnId: txn.id,
      flow: FlowKind.transfer,
      transferFromAccountId: accountId,
      transferToAccountId: profile.accountId,
      transferNeedsRepay: false,
      clearCategory: true,
    );
  } else {
    await edit(txnId: txn.id, flow: FlowKind.excluded, clearCategory: true);
  }
  await SmartRepaymentPlanUseCase(session: session).recordTxnRepayment(
    profileId: profile.id,
    txnId: txn.id,
    amountCents: amountCents,
    occurredOn: txn.occurredAt,
  );
}
