import '../../domain/model/category.dart';
import '../../domain/model/draft.dart';
import '../../domain/model/op.dart';
import '../../domain/model/planning.dart';
import '../../domain/model/time_window.dart';
import '../session/ledger_session.dart';

final class PlanningUseCase {
  const PlanningUseCase({required this.session});

  final LedgerSession session;

  Future<String> addFutureFlow({
    required PlanDirection direction,
    required String title,
    required int amountCents,
    DateTime? expectedAt,
    DateTime? expectedFrom,
    DateTime? expectedTo,
    String? categoryId,
    String? accountId,
    String counterparty = '',
    TimingCertainty timingCertainty = TimingCertainty.likely,
    CommitmentKind commitment = CommitmentKind.discretionary,
  }) async {
    final cleanTitle = _validateCommon(
      direction: direction,
      title: title,
      amountCents: amountCents,
      categoryId: categoryId,
      accountId: accountId,
    );
    final category = _optional(categoryId);
    final account = _optional(accountId);
    final window = _windowOf(expectedFrom, expectedTo);
    if (window != null &&
        expectedAt != null &&
        (expectedAt.isBefore(window.from) || !expectedAt.isBefore(window.to))) {
      throw ArgumentError('计划日期必须落在预期时间窗内');
    }

    late String flowId;
    await session.run((tx) async {
      tx.append((id, now) {
        flowId = id;
        return FutureFlowAdded(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          spec: PlannedFlowSpec(
            id: id,
            direction: direction,
            title: cleanTitle,
            amount: AmountPolicy.fixed(amountCents),
            timingCertainty: timingCertainty,
            commitment: commitment,
            categoryId: category,
            accountId: account,
            counterparty: counterparty.trim(),
            expectedAt: expectedAt,
            expectedWindow: window,
          ),
        );
      });
    });
    return flowId;
  }

  Future<String> createRecurring({
    required PlanDirection direction,
    required String title,
    required int amountCents,
    required DateTime firstDueAt,
    required RecurrenceSpec recurrence,
    DateTime? endDate,
    String? categoryId,
    String? accountId,
    String counterparty = '',
    bool autoDebit = false,
    TimingCertainty timingCertainty = TimingCertainty.fixed,
    CommitmentKind commitment = CommitmentKind.committed,
  }) async {
    final cleanTitle = _validateCommon(
      direction: direction,
      title: title,
      amountCents: amountCents,
      categoryId: categoryId,
      accountId: accountId,
    );
    _validateRecurrence(recurrence, firstDueAt: firstDueAt, endDate: endDate);
    final category = _optional(categoryId);
    final account = _optional(accountId);

    late String ruleId;
    await session.run((tx) async {
      tx.append((id, now) {
        ruleId = id;
        return RecurringRuleCreated(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: id,
          version: RecurringRuleVersion(
            effectiveFrom: firstDueAt,
            direction: direction,
            title: cleanTitle,
            amount: AmountPolicy.fixed(amountCents),
            recurrence: recurrence,
            timingCertainty: timingCertainty,
            commitment: commitment,
            categoryId: category,
            accountId: account,
            counterparty: counterparty.trim(),
            autoDebit: autoDebit,
            endDate: endDate,
          ),
        );
      });
    });
    return ruleId;
  }

  Future<void> reviseRecurring({
    required String ruleId,
    required DateTime effectiveFrom,
    required PlanDirection direction,
    required String title,
    required int amountCents,
    required RecurrenceSpec recurrence,
    DateTime? endDate,
    String? categoryId,
    String? accountId,
    String counterparty = '',
    bool autoDebit = false,
    TimingCertainty timingCertainty = TimingCertainty.fixed,
    CommitmentKind commitment = CommitmentKind.committed,
  }) async {
    if (session.planning.ruleById(ruleId) == null) {
      throw ArgumentError('周期规则不存在');
    }
    final cleanTitle = _validateCommon(
      direction: direction,
      title: title,
      amountCents: amountCents,
      categoryId: categoryId,
      accountId: accountId,
    );
    _validateRecurrence(
      recurrence,
      firstDueAt: effectiveFrom,
      endDate: endDate,
    );
    final category = _optional(categoryId);
    final account = _optional(accountId);

    await session.run((tx) async {
      tx.append(
        (id, now) => RecurringRuleRevised(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: ruleId,
          version: RecurringRuleVersion(
            effectiveFrom: effectiveFrom,
            direction: direction,
            title: cleanTitle,
            amount: AmountPolicy.fixed(amountCents),
            recurrence: recurrence,
            timingCertainty: timingCertainty,
            commitment: commitment,
            categoryId: category,
            accountId: account,
            counterparty: counterparty.trim(),
            autoDebit: autoDebit,
            endDate: endDate,
          ),
        ),
      );
    });
  }

  Future<void> stopRecurring(
    String ruleId, {
    required DateTime effectiveFrom,
  }) async {
    if (session.planning.ruleById(ruleId) == null) {
      throw ArgumentError('周期规则不存在');
    }
    await session.run((tx) async {
      tx.append(
        (id, now) => RecurringRuleStopped(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          ruleId: ruleId,
          effectiveFrom: effectiveFrom,
        ),
      );
    });
  }

  Future<void> skipFutureFlow(String futureFlowId) async {
    final flow = _requireFlow(futureFlowId);
    if (flow.state == FutureFlowState.settled ||
        flow.state == FutureFlowState.cancelled ||
        flow.state == FutureFlowState.skipped) {
      throw ArgumentError('当前状态不能跳过');
    }
    await session.run((tx) async {
      tx.append(
        (id, now) => FutureFlowSkipped(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          futureFlowId: futureFlowId,
        ),
      );
    });
  }

  Future<void> cancelFutureFlow(String futureFlowId) async {
    final flow = _requireFlow(futureFlowId);
    if (flow.state == FutureFlowState.settled ||
        flow.state == FutureFlowState.cancelled ||
        flow.state == FutureFlowState.skipped) {
      throw ArgumentError('当前状态不能取消');
    }
    await session.run((tx) async {
      tx.append(
        (id, now) => FutureFlowCancelled(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          futureFlowId: futureFlowId,
        ),
      );
    });
  }

  Future<void> linkSettlement({
    required String futureFlowId,
    required String txnId,
    required int amountCents,
  }) async {
    if (amountCents <= 0) throw ArgumentError('关联金额必须大于 0');
    final flow = _requireFlow(futureFlowId);
    if (flow.state == FutureFlowState.settled ||
        flow.state == FutureFlowState.skipped ||
        flow.state == FutureFlowState.cancelled ||
        flow.state == FutureFlowState.superseded) {
      throw ArgumentError('当前计划不能关联流水');
    }
    final txn = session.view.txns.where((item) => item.id == txnId).firstOrNull;
    if (txn == null || !txn.isEffective) throw ArgumentError('真实流水不存在');
    final expectedDirection = flow.spec.direction == PlanDirection.inflow
        ? Direction.inflow
        : Direction.outflow;
    if (txn.direction != expectedDirection) {
      throw ArgumentError('真实流水方向与计划不一致');
    }

    final links = _activeLinks();
    final duplicate = links.any(
      (link) => link.futureFlowId == futureFlowId && link.txnId == txnId,
    );
    if (duplicate) throw ArgumentError('已建立结算关联');
    final linkedToTxn = links
        .where((link) => link.txnId == txnId)
        .fold<int>(0, (sum, link) => sum + link.amountCents);
    if (linkedToTxn + amountCents > txn.amountCents) {
      throw ArgumentError('关联金额不能超过真实流水金额');
    }

    await session.run((tx) async {
      tx.append(
        (id, now) => FutureFlowSettlementLinked(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          futureFlowId: futureFlowId,
          txnId: txnId,
          amountCents: amountCents,
        ),
      );
    });
  }

  Future<void> unlinkSettlement({
    required String futureFlowId,
    required String txnId,
  }) async {
    final active = _activeLinks().any(
      (link) => link.futureFlowId == futureFlowId && link.txnId == txnId,
    );
    if (!active) throw ArgumentError('结算关联不存在');
    await session.run((tx) async {
      tx.append(
        (id, now) => FutureFlowSettlementUnlinked(
          id: id,
          deviceId: tx.deviceId,
          recordedAt: now,
          futureFlowId: futureFlowId,
          txnId: txnId,
        ),
      );
    });
  }

  FutureFlow _requireFlow(String futureFlowId) {
    final flow = session.planning.flows
        .where((item) => item.spec.id == futureFlowId)
        .firstOrNull;
    if (flow == null) throw ArgumentError('未来流水不存在');
    return flow;
  }

  String _validateCommon({
    required PlanDirection direction,
    required String title,
    required int amountCents,
    String? categoryId,
    String? accountId,
  }) {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) throw ArgumentError('名称不能为空');
    if (amountCents <= 0) throw ArgumentError('金额必须大于 0');
    final category = _optional(categoryId);
    if (category != null) {
      final node = session.view.categories.byId(category);
      if (node == null || session.view.categories.isArchived(category)) {
        throw ArgumentError('类目不存在或已停用');
      }
      final expected = direction == PlanDirection.inflow
          ? CategoryKind.income
          : CategoryKind.expense;
      if (node.kind != expected) throw ArgumentError('类目方向不一致');
    }
    final account = _optional(accountId);
    if (account != null &&
        !session.view.accounts.any(
          (item) => item.id == account && !item.deleted,
        )) {
      throw ArgumentError('账户不存在');
    }
    return cleanTitle;
  }

  void _validateRecurrence(
    RecurrenceSpec recurrence, {
    required DateTime firstDueAt,
    DateTime? endDate,
  }) {
    if (recurrence.interval <= 0) throw ArgumentError('周期必须大于 0');
    if (endDate != null && endDate.isBefore(firstDueAt)) {
      throw ArgumentError('重复结束日不能早于首次日期');
    }
  }

  TimeWindow? _windowOf(DateTime? from, DateTime? to) {
    if (from == null && to == null) return null;
    if (from == null || to == null || !from.isBefore(to)) {
      throw ArgumentError('预期时间窗无效');
    }
    return TimeWindow(from, to);
  }

  String? _optional(String? value) {
    final text = value?.trim();
    return text == null || text.isEmpty ? null : text;
  }

  List<FutureFlowSettlementLinked> _activeLinks() {
    final active = <String, FutureFlowSettlementLinked>{};
    for (final op in session.evidence.decisions) {
      switch (op) {
        case FutureFlowSettlementLinked link:
          active['${link.futureFlowId}|${link.txnId}'] = link;
        case FutureFlowSettlementUnlinked unlink:
          active.remove('${unlink.futureFlowId}|${unlink.txnId}');
        default:
          break;
      }
    }
    return List.unmodifiable(active.values);
  }
}
