import '../../domain/model/category.dart';
import '../../domain/model/ledger_view.dart';
import '../../domain/model/op.dart';
import '../../domain/model/plan.dart';
import '../session/ledger_session.dart';

/// 查询一个计划下用户能回看的真实收支流水。
///
/// 覆盖三类来源：
/// - 统一计划写入 / 关联的结算记录；
/// - 旧计划期次的结算关联；
/// - 旧计划按期间与类目归集、但还没有显式关联的支出。
final class PlanActualTxnQuery {
  const PlanActualTxnQuery({required this.session});

  final LedgerSession session;

  List<Txn> call(String planId) {
    final txnsById = {for (final txn in session.view.txnsOf()) txn.id: txn};
    final linkedIds = <String>{};
    final result = <Txn>[];

    void add(Txn? txn) {
      if (txn == null || !linkedIds.add(txn.id)) return;
      result.add(txn);
    }

    for (final settlement in session.planFunding.settlementsOf(planId)) {
      if (settlement.ledgerTxnId.isEmpty) continue;
      add(txnsById[settlement.ledgerTxnId]);
    }

    // 攒钱计划「攒一笔」写入的调拨流水 / 关联的收入流水记在存入明细上。
    for (final record in session.planSavingLedger.recordsOf(planId)) {
      final txnId = record.ledgerTxnId;
      if (txnId != null) add(txnsById[txnId]);
    }

    final legacyLinks = _activeLegacyLinks();
    final flowById = {
      for (final flow in session.planning.flows) flow.spec.id: flow,
    };
    for (final entry in legacyLinks.entries) {
      final flow = flowById[entry.key];
      if (flow == null || flow.planId != planId) continue;
      for (final txnId in entry.value.keys) {
        add(txnsById[txnId]);
      }
    }

    _addCollectedExpenses(
      planId,
      txnsById: txnsById,
      alreadyAdded: linkedIds,
      add: add,
    );

    result.sort((a, b) {
      final byTime = b.occurredAt.compareTo(a.occurredAt);
      return byTime != 0 ? byTime : b.id.compareTo(a.id);
    });
    return result;
  }

  /// `期次 id -> 流水 id -> 关联金额`，只保留最新关联状态。
  Map<String, Map<String, int>> _activeLegacyLinks() {
    final links = <String, Map<String, int>>{};
    for (final op in session.evidence.decisions) {
      switch (op) {
        case FutureFlowSettlementLinked(
          :final futureFlowId,
          :final txnId,
          :final amountCents,
        ):
          (links[futureFlowId] ??= {})[txnId] = amountCents;
        case FutureFlowSettlementUnlinked(:final futureFlowId, :final txnId):
          links[futureFlowId]?.remove(txnId);
        default:
          break;
      }
    }
    return links;
  }

  void _addCollectedExpenses(
    String planId, {
    required Map<String, Txn> txnsById,
    required Set<String> alreadyAdded,
    required void Function(Txn? txn) add,
  }) {
    final summary = session.planView.summaryById(planId);
    if (summary == null || summary.collectedExpenseCents <= 0) return;
    final spec = summary.plan.spec;
    final start = spec.startAt;
    final end = spec.endAt;
    if (start == null || end == null) return;
    final endExclusive = DateTime(end.year, end.month, end.day + 1);
    for (final txn in txnsById.values) {
      if (alreadyAdded.contains(txn.id) || !txn.isEffective) continue;
      if (txn.occurredAt.isBefore(start) ||
          !txn.occurredAt.isBefore(endExclusive)) {
        continue;
      }
      if (spec.collect == PlanCollect.category &&
          !_matchesCategory(
            session.view.categories,
            txn.categoryId,
            spec.collectCategoryId,
          )) {
        continue;
      }
      if (txn.effects.economicExpenseCents > 0) add(txn);
    }
  }

  bool _matchesCategory(CategoryTree tree, String? actualId, String? targetId) {
    if (actualId == null || targetId == null) return false;
    var current = tree.byId(actualId);
    final seen = <String>{};
    while (current != null && seen.add(current.id)) {
      if (current.id == targetId) return true;
      current = tree.byId(current.parentId);
    }
    return false;
  }
}
