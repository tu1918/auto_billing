import '../../core/money.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_funding.dart';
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
    this.ruleId,
  });

  final PlanBudgetNode node;

  /// 还没被结算的剩余金额。
  @override
  final int outstandingCents;

  /// 由周期规则生成的期次。
  final bool isRecurring;

  /// 生成这个期次的周期规则；一次性计划为空。
  final String? ruleId;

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
        ruleId: ruleByNode[node.id],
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
  await _applyWriteOffTarget(
    session: session,
    txnId: txnId,
    target: target,
    amountCents: amountCents,
    method: method,
    replacePlanLink: true,
  );
}

/// 把一条已落账的流水核销到多个对象上。
///
/// 金额已经按从前到后分配好（见 [allocateWriteOffShares]）：每个条目分到多少
/// 就核销多少。计划条目可以分给多个计划：第一条替换流水的计划归属（撤销
/// 之前残留的归属），后面的只追加。
Future<void> applyTxnWriteOffs({
  required LedgerSession session,
  required String txnId,
  required List<WriteOffShare> shares,
  RepaymentMethod method = RepaymentMethod.partial,
}) async {
  if (shares.isEmpty) throw ArgumentError('没有要核销的对象');
  var planLinked = false;
  for (final share in shares) {
    final target = share.item.target;
    // 全额结清的条目不受还款方式影响；只有部分结清才按选定的方式处理。
    final itemMethod = share.amountCents < share.item.outstandingCents
        ? method
        : RepaymentMethod.partial;
    if (!target.methods.contains(itemMethod)) {
      throw ArgumentError('这个对象不支持${itemMethod.label}');
    }
    await _applyWriteOffTarget(
      session: session,
      txnId: txnId,
      target: target,
      amountCents: share.amountCents,
      method: itemMethod,
      replacePlanLink: !planLinked,
    );
    if (target is WriteOffPlanTarget) planLinked = true;
  }
}

Future<void> _applyWriteOffTarget({
  required LedgerSession session,
  required String txnId,
  required WriteOffTarget target,
  required int amountCents,
  required RepaymentMethod method,
  required bool replacePlanLink,
}) async {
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
      if (replacePlanLink) {
        await PlanFundingUseCase(
          session: session,
        ).setExistingTxnPlan(txnId: txnId, nodeId: node.id, amountCents: applied);
      } else {
        // 一笔流水可以分摊到多个计划：后面的计划只追加归属。
        await PlanFundingUseCase(session: session).linkExisting(
          kind: expected == Direction.inflow
              ? PlanSettlementKind.incomeReceived
              : PlanSettlementKind.expensePaid,
          nodeId: node.id,
          txnId: txnId,
          amountCents: applied,
        );
      }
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

/// 核销对象的类别。
///
/// 往来对象按对象名聚合名下多笔待还 / 待收；周期计划按生成规则聚合各期次；
/// 一次性计划与信贷产品各自成条。
enum WriteOffObjectKind { party, plan, creditProduct }

/// 对象名下的一条待还 / 待收，是核销的最小单位。
final class WriteOffItem {
  const WriteOffItem({
    required this.id,
    required this.title,
    required this.outstandingCents,
    required this.target,
    this.subtitle = '',
  });

  final String id;
  final String title;

  /// 这条还没结清的金额。
  final int outstandingCents;

  /// 核销真正写到的对象。
  final WriteOffTarget target;

  /// 补充说明：约定日期、原因等。
  final String subtitle;
}

/// 一个可以核销的对象。
final class WriteOffObject {
  const WriteOffObject({
    required this.id,
    required this.title,
    required this.kind,
    required this.items,
    this.subtitle = '',
  });

  final String id;
  final String title;
  final WriteOffObjectKind kind;

  /// 对象名下的待还 / 待收条目，按从前到后排列。
  final List<WriteOffItem> items;

  final String subtitle;

  /// 对象名下未结金额合计。
  int get outstandingCents =>
      items.fold(0, (sum, item) => sum + item.outstandingCents);
}

/// 一次核销里某条目分到的金额。
final class WriteOffShare {
  const WriteOffShare({required this.item, required this.amountCents});

  final WriteOffItem item;
  final int amountCents;
}

/// 当前可以核销的对象（按对象分组）。
///
/// 待收列计划层的待收与对外待收欠条；待还列计划层的待付、未结的信贷产品
/// 与对外借入。同一往来对象的多笔欠条合成一个对象，周期计划的各期次
/// 也合成一个对象，便于一次按金额自动匹配。
List<WriteOffObject> writeOffObjects(
  LedgerSession session, {
  required WriteOffDirection direction,
}) {
  if (direction == WriteOffDirection.receivable) {
    return [
      ..._planObjects(session, receivable: true),
      ..._partyObjects(session, receivable: true),
    ];
  }
  return [
    ..._planObjects(session, receivable: false),
    ..._productObjects(session),
    ..._partyObjects(session, receivable: false),
  ];
}

/// 往来对象：按对象名聚合名下未结的待收 / 待还欠条。
List<WriteOffObject> _partyObjects(
  LedgerSession session, {
  required bool receivable,
}) {
  final borrows = [
    for (final borrow in session.view.borrows)
      if ((receivable ? borrow.isExternalReceivable : borrow.isPayable) &&
          !borrow.cancelled &&
          borrow.outstandingCents > 0)
        borrow,
  ]..sort((a, b) {
        // 同一对象内从前往后核销：先冲最早发生的欠条。
        final byTime = a.borrowedAt.compareTo(b.borrowedAt);
        return byTime != 0 ? byTime : a.id.compareTo(b.id);
      });
  final groups = <String, List<Borrow>>{};
  final nameless = <Borrow>[];
  for (final borrow in borrows) {
    final name = borrow.externalParty?.trim() ?? '';
    if (name.isEmpty) {
      nameless.add(borrow);
      continue;
    }
    groups.putIfAbsent(name, () => []).add(borrow);
  }
  return [
    for (final entry in groups.entries)
      WriteOffObject(
        id: 'party:${entry.key}',
        title: entry.key,
        kind: WriteOffObjectKind.party,
        subtitle: '${entry.value.length} 笔待${receivable ? '收' : '还'}',
        items: [
          for (final borrow in entry.value)
            _borrowItem(borrow, receivable: receivable),
        ],
      ),
    for (final borrow in nameless)
      WriteOffObject(
        id: 'borrow:${borrow.id}',
        title: _borrowTitle(borrow, receivable),
        kind: WriteOffObjectKind.party,
        items: [_borrowItem(borrow, receivable: receivable)],
      ),
  ];
}

WriteOffItem _borrowItem(Borrow borrow, {required bool receivable}) {
  final reason = borrow.reason.trim();
  return WriteOffItem(
    id: borrow.id,
    title: reason.isEmpty
        ? (receivable ? '待收欠条' : '待还欠条')
        : reason,
    outstandingCents: borrow.outstandingCents,
    target: WriteOffBorrowTarget(borrow: borrow, receivable: receivable),
    subtitle: _borrowSubtitle(borrow),
  );
}

String _borrowTitle(Borrow borrow, bool receivable) {
  final party = borrow.externalParty?.trim() ?? '';
  if (party.isNotEmpty) return party;
  final reason = borrow.reason.trim();
  return reason.isEmpty ? (receivable ? '待收对象' : '待还对象') : reason;
}

String _borrowSubtitle(Borrow borrow) {
  final parts = <String>['${_shortDate(borrow.borrowedAt)} 发生'];
  final dueAt = borrow.dueAt;
  if (dueAt != null) parts.add('约定 ${_shortDate(dueAt)}');
  return parts.join(' · ');
}

/// 计划对象：周期规则生成的各期次合成一个对象，一次性计划各自成条。
List<WriteOffObject> _planObjects(
  LedgerSession session, {
  required bool receivable,
}) {
  final targets = _planTargets(session, receivable: receivable);
  final byRule = <String, List<WriteOffPlanTarget>>{};
  final singles = <WriteOffPlanTarget>[];
  for (final target in targets) {
    final ruleId = target.ruleId;
    if (ruleId == null) {
      singles.add(target);
      continue;
    }
    byRule.putIfAbsent(ruleId, () => []).add(target);
  }
  return [
    for (final entry in byRule.entries)
      WriteOffObject(
        id: 'rule:${entry.key}',
        title:
            session.planRecurrences.byId(entry.key)?.title ??
            entry.value.first.title,
        kind: WriteOffObjectKind.plan,
        subtitle: '${entry.value.length} 期',
        items: [for (final target in entry.value) _planItem(target)],
      ),
    for (final target in singles)
      WriteOffObject(
        id: 'node:${target.node.id}',
        title: target.title,
        kind: WriteOffObjectKind.plan,
        items: [_planItem(target)],
      ),
  ];
}

WriteOffItem _planItem(WriteOffPlanTarget target) {
  final period = target.node.period;
  final end = period.end;
  return WriteOffItem(
    id: target.node.id,
    title: end == null
        ? '${_shortDate(period.start)} 起'
        : '${_shortDate(period.start)} ~ ${_shortDate(end)}',
    outstandingCents: target.outstandingCents,
    target: target,
    subtitle: target.isRecurring ? '周期期次' : '待收待还',
  );
}

/// 信贷产品：未结期次的余额合计，内部按期次从前往后冲减。
List<WriteOffObject> _productObjects(LedgerSession session) {
  final plans = session.smartRepaymentPlans;
  final objects = <WriteOffObject>[];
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
    objects.add(
      WriteOffObject(
        id: 'product:${profile.id}',
        title: profile.title,
        kind: WriteOffObjectKind.creditProduct,
        subtitle: '${open.length} 期未结',
        items: [
          WriteOffItem(
            id: profile.id,
            title: '未结期次合计',
            outstandingCents: remaining,
            target: WriteOffCreditProductTarget(
              profile: profile,
              outstandingCents: remaining,
              openOccurrences: open.length,
            ),
          ),
        ],
      ),
    );
  }
  objects.sort((a, b) => a.title.compareTo(b.title));
  return objects;
}

/// 按金额从前到后匹配对象名下的条目。
///
/// 金额先冲最早的条目，覆盖到的条目都算被匹配；最后一条可能只被覆盖一部分，
/// 那部分留在该条目上（部分还款 / 部分收回）。
List<WriteOffItem> matchWriteOffItems(
  List<WriteOffItem> items,
  int amountCents,
) {
  final matched = <WriteOffItem>[];
  var left = amountCents;
  for (final item in items) {
    if (left <= 0) break;
    matched.add(item);
    left -= item.outstandingCents;
  }
  return matched;
}

/// 把本次核销的金额按从前到后分给选中的条目。
///
/// 待收按未收余额封顶：分不完的差额仍留在收入流水里算收入。
/// 待还要求选中条目的未结金额合计不小于本次金额，否则返回 null
/// （超出待还金额）。
List<WriteOffShare>? allocateWriteOffShares(
  List<WriteOffItem> items,
  int amountCents, {
  required bool income,
}) {
  final total = items.fold(0, (sum, item) => sum + item.outstandingCents);
  if (!income && amountCents > total) return null;
  var left = income && amountCents > total ? total : amountCents;
  final shares = <WriteOffShare>[];
  for (final item in items) {
    if (left <= 0) break;
    final share = left < item.outstandingCents ? left : item.outstandingCents;
    if (share <= 0) continue;
    shares.add(WriteOffShare(item: item, amountCents: share));
    left -= share;
  }
  return shares;
}

String _shortDate(DateTime at) =>
    '${at.year}-${at.month.toString().padLeft(2, '0')}-'
    '${at.day.toString().padLeft(2, '0')}';
