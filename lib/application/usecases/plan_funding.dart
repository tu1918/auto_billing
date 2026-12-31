import '../../domain/derive_plan_budget.dart';
import '../../domain/derive_plan_funding.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/evidence.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan_budget.dart';
import '../../domain/model/plan_funding.dart';
import '../session/ledger_session.dart';
import 'add_txn.dart';

final class PlanFundingUseCase {
  const PlanFundingUseCase({required this.session});

  final LedgerSession session;

  Future<String> createNeed(CreatePlanFundingNeed command) async {
    final dueOn = _day(command.dueOn);
    var id = '';
    await session.run((tx) async {
      final node = derivePlanBudgetView(tx.evidence).byId(command.nodeId);
      if (node == null) throw ArgumentError('计划预算不存在');
      if (node.direction != PlanBudgetDirection.outflow) {
        throw ArgumentError('只有支出计划可以创建资金需求');
      }
      if (command.amountCents <= 0) throw ArgumentError('资金需求金额必须大于 0');
      if (!node.period.containsDay(dueOn)) {
        throw ArgumentError('资金需求日期必须位于支出计划期间内');
      }
      final funding = derivePlanFundingView(tx.evidence);
      final existing = funding.needs
          .where((need) => need.nodeId == node.id)
          .fold(0, (sum, need) => sum + need.amountCents);
      if (existing + command.amountCents > node.amountCents) {
        throw ArgumentError('同一支出计划的资金需求不能超过预算总额');
      }
      tx.append((opId, now) {
        id = opId;
        return PlanFundingNeedCreated(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          need: PlanFundingNeed(
            id: opId,
            nodeId: node.id,
            amountCents: command.amountCents,
            dueOn: dueOn,
          ),
        );
      });
    });
    return id;
  }

  Future<String> reserve(ReserveAccountFunds command) async {
    final reservedOn = _day(command.reservedOn);
    var id = '';
    await session.run((tx) async {
      if (command.amountCents <= 0) throw ArgumentError('预留金额必须大于 0');
      final funding = derivePlanFundingView(tx.evidence);
      final progress = funding.progressOf(command.needId);
      final account = _account(command.accountId);
      if (command.amountCents > progress.unbackedGapCents) {
        throw ArgumentError('预留会超过资金需求尚未覆盖的部分');
      }
      final balance = session.view.balancesCents[account.id] ?? 0;
      final usable = funding.usableBalance(account.id, balance);
      if (command.amountCents > usable) {
        throw ArgumentError('账户可用余额不足以提供这笔预留');
      }
      tx.append((opId, now) {
        id = opId;
        return AccountFundsReserved(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          reservation: AccountFundReservation(
            id: opId,
            needId: command.needId,
            accountId: account.id,
            amountCents: command.amountCents,
            reservedOn: reservedOn,
          ),
        );
      });
    });
    return id;
  }

  Future<void> release(ReleaseAccountFunds command) async {
    if (command.amountCents <= 0) throw ArgumentError('释放金额必须大于 0');
    await session.run((tx) async {
      final funding = derivePlanFundingView(tx.evidence);
      if (funding.reservationById(command.reservationId) == null) {
        throw ArgumentError('资金预留不存在');
      }
      if (command.amountCents >
          funding.remainingReservation(command.reservationId)) {
        throw ArgumentError('释放金额超过仍未使用的预留');
      }
      final release = AccountFundsReleased(
        reservationId: command.reservationId,
        amountCents: command.amountCents,
        releasedOn: _day(command.releasedOn),
      );
      tx.append(
        (opId, now) => AccountFundsReleasedOp(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          release: release,
        ),
      );
    });
  }

  Future<String> coverWithIncome(CoverPlanFundingNeed command) async {
    final expectedOn = _day(command.expectedOn);
    var id = '';
    await session.run((tx) async {
      if (command.amountCents <= 0) throw ArgumentError('收入覆盖金额必须大于 0');
      final funding = derivePlanFundingView(tx.evidence);
      final progress = funding.progressOf(command.needId);
      if (command.amountCents > progress.unbackedGapCents) {
        throw ArgumentError('收入覆盖超过尚未安排的资金需求');
      }
      if (expectedOn.isAfter(progress.need.dueOn)) {
        throw ArgumentError('预计收入日期晚于这笔资金需求的日期');
      }
      final view = derivePlanBudgetView(tx.evidence);
      final inflow = view.byId(command.inflowNodeId);
      if (inflow == null || inflow.direction != PlanBudgetDirection.inflow) {
        throw ArgumentError('覆盖来源必须是收入计划');
      }
      if (!inflow.period.containsDay(expectedOn)) {
        throw ArgumentError('预计到账日必须位于收入计划期间内');
      }
      final already = funding.activeIncomeCoverageOfNode(inflow.id);
      if (already + command.amountCents > inflow.amountCents) {
        throw ArgumentError('收入计划不能覆盖超过自身收入目标的金额');
      }
      tx.append((opId, now) {
        id = opId;
        return IncomeCoverageAdded(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          coverage: IncomeFundingCoverage(
            id: opId,
            needId: command.needId,
            inflowNodeId: inflow.id,
            amountCents: command.amountCents,
            expectedOn: expectedOn,
          ),
        );
      });
    });
    return id;
  }

  Future<void> withdrawIncomeCoverage(String coverageId) async {
    await session.run((tx) async {
      final funding = derivePlanFundingView(tx.evidence);
      if (!funding.coverages.any((coverage) => coverage.id == coverageId) ||
          !funding.isCoverageActive(coverageId)) {
        throw ArgumentError('有效的收入覆盖不存在');
      }
      final withdrawnOn = _day(session.now);
      tx.append(
        (opId, now) => IncomeCoverageWithdrawn(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          coverageId: coverageId,
          withdrawnOn: withdrawnOn,
        ),
      );
    });
  }

  Future<String> confirmIncomeReceived(ConfirmPlanIncomeReceived command) =>
      _settle(
        PlanSettlementKind.incomeReceived,
        command.nodeId,
        command.accountId,
        command.amountCents,
        command.occurredOn,
        command.counterparty,
        command.description,
      );

  Future<String> confirmExpensePaid(ConfirmPlanExpensePaid command) => _settle(
    PlanSettlementKind.expensePaid,
    command.nodeId,
    command.accountId,
    command.amountCents,
    command.occurredOn,
    command.counterparty,
    command.description,
    needId: command.needId,
    reservationId: command.reservationId,
  );

  /// 把账本里已经存在的流水归属到计划，不再次写入流水或改变余额。
  /// 把一笔流水追加归属到计划：不撤销流水已有的归属，
  /// 一笔流水可以分摊给多个计划。
  Future<void> linkExisting({
    required PlanSettlementKind kind,
    required String nodeId,
    required String txnId,
    required int amountCents,
  }) => _linkExisting(kind, nodeId, txnId, amountCents);

  Future<void> linkExistingIncome({
    required String nodeId,
    required String txnId,
    required int amountCents,
  }) => _linkExisting(
    PlanSettlementKind.incomeReceived,
    nodeId,
    txnId,
    amountCents,
  );

  Future<void> linkExistingExpense({
    required String nodeId,
    required String txnId,
    required int amountCents,
  }) =>
      _linkExisting(PlanSettlementKind.expensePaid, nodeId, txnId, amountCents);

  /// 给没有绑定真实流水的往来结算写一条计划结算记录。
  ///
  /// 对象排期期次仍按金额结清；[ledgerTxnId] 用派生层约定给合成结算流水
  /// 的 id，计划层只按金额和路径汇总，不要求流水真的存在。
  Future<void> recordBorrowSettlement({
    required String nodeId,
    required PlanSettlementKind kind,
    required int amountCents,
    required DateTime occurredOn,
    required String ledgerTxnId,
    String? accountId,
  }) async {
    if (amountCents <= 0) throw ArgumentError('结算金额必须大于 0');
    await session.run((tx) async {
      final node = derivePlanBudgetView(tx.evidence).byId(nodeId);
      if (node == null) throw ArgumentError('计划预算不存在');
      final expectedDirection = kind == PlanSettlementKind.incomeReceived
          ? PlanBudgetDirection.inflow
          : PlanBudgetDirection.outflow;
      if (node.direction != expectedDirection) {
        throw ArgumentError('实际收付方向与计划方向不一致');
      }
      tx.append(
        (opId, now) => PlanFundingSettlementConfirmed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          settlement: PlanSettlementConfirmed(
            id: opId,
            kind: kind,
            nodeId: node.id,
            accountId: accountId ?? unassignedAccountId,
            amountCents: amountCents,
            occurredOn: occurredOn,
            ledgerTxnId: ledgerTxnId,
            path: _settlementPath(tx.evidence, node.id, occurredOn),
          ),
        ),
      );
    });
  }

  /// 更换或取消一条流水当前的计划归属。
  ///
  /// [nodeId] 为空时只撤销旧归属；否则在同一批 op 中撤销旧记录并写入新计划，
  /// 保持流水总额、账户余额和其他账本数据不变。
  Future<void> setExistingTxnPlan({
    required String txnId,
    required String? nodeId,
    required int amountCents,
  }) async {
    await session.run((tx) async {
      final txn = session.view
          .txnsOf()
          .where((value) => value.id == txnId)
          .firstOrNull;
      if (txn == null) throw ArgumentError('流水不存在');
      final kind = txn.flow == FlowKind.income
          ? PlanSettlementKind.incomeReceived
          : PlanSettlementKind.expensePaid;
      _validateExistingTxnLink(txn: txn, kind: kind, settledCents: 0);

      PlanBudgetNode? node;
      if (nodeId != null) {
        if (amountCents <= 0) throw ArgumentError('关联金额必须大于 0');
        if (amountCents > txn.amountCents) {
          throw ArgumentError('关联金额超过这笔流水的金额');
        }
        node = derivePlanBudgetView(tx.evidence).byId(nodeId);
        if (node == null) throw ArgumentError('计划预算不存在');
      } else if (amountCents != 0) {
        throw ArgumentError('取消计划归属时金额必须为零');
      }

      final funding = derivePlanFundingView(tx.evidence);
      final existing = funding.settlements
          .where((settlement) => settlement.ledgerTxnId == txnId)
          .toList(growable: false);
      for (final settlement in existing) {
        tx.append(
          (opId, now) => PlanFundingSettlementRevoked(
            id: opId,
            deviceId: tx.deviceId,
            recordedAt: now,
            settlementId: settlement.id,
          ),
        );
      }
      if (node != null) {
        _appendExistingTxnLink(
          tx,
          node: node,
          kind: kind,
          txn: txn,
          amountCents: amountCents,
        );
      }
    });
  }

  /// 把多笔流水的未归属金额一次性写进同一个计划。
  ///
  /// 整批先校验、再追加 op；任意一笔不适用时不会留下部分关联。
  /// 已经全部归属的流水不重复写入，返回本次真正关联的笔数。
  Future<int> linkExistingTransactions({
    required String nodeId,
    required Iterable<String> txnIds,
  }) async {
    final ids = txnIds.toSet().toList(growable: false);
    if (ids.isEmpty) return 0;

    var linked = 0;
    await session.run((tx) async {
      final node = derivePlanBudgetView(tx.evidence).byId(nodeId);
      if (node == null) throw ArgumentError('计划预算不存在');
      final txnsById = {for (final txn in session.view.txnsOf()) txn.id: txn};
      final funding = derivePlanFundingView(tx.evidence);

      final prepared =
          <({Txn txn, int amountCents, PlanSettlementKind kind})>[];
      for (final txnId in ids) {
        final txn = txnsById[txnId];
        if (txn == null) throw ArgumentError('流水不存在');
        final kind = txn.flow == FlowKind.income
            ? PlanSettlementKind.incomeReceived
            : PlanSettlementKind.expensePaid;
        final settledCents = funding.settlements
            .where((value) => value.ledgerTxnId == txnId)
            .fold<int>(0, (sum, value) => sum + value.amountCents);
        _validateExistingTxnLink(
          txn: txn,
          kind: kind,
          settledCents: settledCents,
        );
        final remainingCents = txn.amountCents - settledCents;
        if (remainingCents > 0) {
          prepared.add((txn: txn, amountCents: remainingCents, kind: kind));
        }
      }

      for (final item in prepared) {
        _appendExistingTxnLink(
          tx,
          node: node,
          kind: item.kind,
          txn: item.txn,
          amountCents: item.amountCents,
        );
      }
      linked = prepared.length;
    });
    return linked;
  }

  Future<void> _linkExisting(
    PlanSettlementKind kind,
    String nodeId,
    String txnId,
    int amountCents,
  ) async {
    await session.run((tx) async {
      if (amountCents <= 0) throw ArgumentError('关联金额必须大于 0');
      final node = derivePlanBudgetView(tx.evidence).byId(nodeId);
      if (node == null) throw ArgumentError('计划预算不存在');
      final txn = session.view
          .txnsOf()
          .where((value) => value.id == txnId)
          .firstOrNull;
      if (txn == null) throw ArgumentError('流水不存在');
      final funding = derivePlanFundingView(tx.evidence);
      final alreadyLinked = funding.settlements
          .where((value) => value.ledgerTxnId == txnId)
          .fold(0, (sum, value) => sum + value.amountCents);
      _validateExistingTxnLink(
        txn: txn,
        kind: kind,
        settledCents: alreadyLinked,
      );
      if (amountCents > txn.amountCents - alreadyLinked) {
        throw ArgumentError('关联金额超过这笔流水尚未归属的金额');
      }
      _appendExistingTxnLink(
        tx,
        node: node,
        kind: kind,
        txn: txn,
        amountCents: amountCents,
      );
    });
  }

  void _validateExistingTxnLink({
    required Txn txn,
    required PlanSettlementKind kind,
    required int settledCents,
  }) {
    final expectedTxnDirection = kind == PlanSettlementKind.incomeReceived
        ? Direction.inflow
        : Direction.outflow;
    if (txn.direction != expectedTxnDirection ||
        (txn.flow != FlowKind.income && txn.flow != FlowKind.expense)) {
      throw ArgumentError('关联类型与流水的收支方向不一致');
    }
    if (settledCents > txn.amountCents) {
      throw ArgumentError('这笔流水的关联金额已超过流水金额');
    }
  }

  void _appendExistingTxnLink(
    LedgerTx tx, {
    required PlanBudgetNode node,
    required PlanSettlementKind kind,
    required Txn txn,
    required int amountCents,
  }) {
    // 没有归属账户的流水照样可以结算：钱进了内部资金池，只是没有细分到某个账户。
    tx.append(
      (opId, now) => PlanFundingSettlementConfirmed(
        id: opId,
        deviceId: tx.deviceId,
        recordedAt: now,
        settlement: PlanSettlementConfirmed(
          id: opId,
          kind: kind,
          nodeId: node.id,
          accountId: txn.accountId ?? unassignedAccountId,
          amountCents: amountCents,
          occurredOn: txn.occurredAt,
          ledgerTxnId: txn.id,
          path: _settlementPath(tx.evidence, node.id, txn.occurredAt),
        ),
      ),
    );
  }

  Future<String> _settle(
    PlanSettlementKind kind,
    String nodeId,
    String accountId,
    int amountCents,
    DateTime occurredOnDate,
    String counterparty,
    String description, {
    String? needId,
    String? reservationId,
  }) async {
    final occurredOn = _day(occurredOnDate);
    var ledgerTxnId = '';
    await session.run((tx) async {
      if (amountCents <= 0) throw ArgumentError('实际收付金额必须大于 0');
      final plans = derivePlanBudgetView(tx.evidence);
      final node = plans.byId(nodeId);
      if (node == null) throw ArgumentError('计划预算不存在');
      final expectedDirection = kind == PlanSettlementKind.incomeReceived
          ? PlanBudgetDirection.inflow
          : PlanBudgetDirection.outflow;
      if (node.direction != expectedDirection) {
        throw ArgumentError('实际收付方向与计划方向不一致');
      }
      final account = _account(accountId);
      final funding = derivePlanFundingView(tx.evidence);
      String? effectiveNeedId = needId;
      if (kind == PlanSettlementKind.expensePaid) {
        if (reservationId != null) {
          final reservation = funding.reservationById(reservationId);
          if (reservation == null) throw ArgumentError('资金预留不存在');
          final remaining = funding.remainingReservation(reservationId);
          if (remaining < amountCents) {
            throw ArgumentError('付款金额超过预留的可用金额');
          }
          if (reservation.accountId != account.id) {
            throw ArgumentError('付款账户与预留账户不一致');
          }
          if (effectiveNeedId != null &&
              effectiveNeedId != reservation.needId) {
            throw ArgumentError('付款指定的资金需求与预留不一致');
          }
          effectiveNeedId = reservation.needId;
        }
        if (effectiveNeedId != null) {
          final need = funding.needById(effectiveNeedId);
          if (need == null) throw ArgumentError('资金需求不存在');
          if (need.nodeId != node.id) {
            throw ArgumentError('资金需求不属于这个支出计划');
          }
        }
      } else if (reservationId != null || needId != null) {
        throw ArgumentError('实际收入不能绑定支出预留或资金需求');
      }

      final semantics = session.planSemantics.of(node.id);
      final categoryId = semantics?.categoryId;
      final flow = kind == PlanSettlementKind.incomeReceived
          ? FlowKind.income
          : FlowKind.expense;
      final direction = kind == PlanSettlementKind.incomeReceived
          ? Direction.inflow
          : Direction.outflow;
      tx.append((opId, now) {
        ledgerTxnId = 'manual:$opId';
        return TxnAdded(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          accountHint: account.displayName,
          occurredAt: occurredOnDate,
          amountCents: amountCents,
          direction: direction,
          flow: flow,
          counterparty: counterparty.trim(),
          description: description.trim().isEmpty
              ? node.title
              : description.trim(),
          categoryId: categoryId,
          affectsBalance: true,
        );
      });
      tx.append(
        (opId, now) => PlanFundingSettlementConfirmed(
          id: opId,
          deviceId: tx.deviceId,
          recordedAt: now,
          settlement: PlanSettlementConfirmed(
            id: opId,
            kind: kind,
            nodeId: node.id,
            accountId: account.id,
            amountCents: amountCents,
            occurredOn: occurredOn,
            ledgerTxnId: ledgerTxnId,
            path: _settlementPath(tx.evidence, node.id, occurredOn),
            needId: effectiveNeedId,
            reservationId: reservationId,
          ),
        ),
      );
    });
    return ledgerTxnId;
  }

  /// 内部划转只调用账户域已有命令，不修改任何计划预算。
  Future<void> transferBetweenOwnAccounts({
    required String fromAccountId,
    required String toAccountId,
    required int amountCents,
    required DateTime occurredOn,
  }) async {
    final from = _account(fromAccountId);
    final to = _account(toAccountId);
    if (from.id == to.id) throw ArgumentError('转出与转入不能是同一个账户');
    await AddTxnUseCase(session: session)(
      accountHint: from.displayName,
      amountCents: amountCents,
      flow: FlowKind.transfer,
      direction: Direction.outflow,
      occurredAt: occurredOn,
      transferFromAccountHint: from.displayName,
      transferToAccountHint: to.displayName,
      transferAmountCents: amountCents,
    );
  }

  /// 结算发生那天的树里，[nodeId] 与它全部祖先的快照。
  ///
  /// 节点在那天还不存在时退回当前树，保证路径至少包含节点自己。
  List<String> _settlementPath(Evidence evidence, String nodeId, DateTime day) {
    final onDay = planSettlementPath(
      derivePlanBudgetViewOn(evidence, day),
      nodeId,
    );
    if (onDay.isNotEmpty) return onDay;
    return planSettlementPath(derivePlanBudgetView(evidence), nodeId);
  }

  Account _account(String id) {
    for (final account in session.view.accounts) {
      if (account.id == id && !account.deleted) return account;
    }
    throw ArgumentError('账户不存在');
  }

  DateTime _day(DateTime value) => DateTime(value.year, value.month, value.day);
}
