import '../model/draft.dart';
import '../model/ledger_view.dart';

/// 一笔待收回 / 待还流水与某条真实入账（还款）流水的匹配建议。
final class AdvanceMatchCandidate {
  const AdvanceMatchCandidate({
    required this.borrowId,
    required this.txnId,
    required this.settleCents,
    required this.surplusCents,
    required this.score,
    required this.distanceHours,
  });

  final String borrowId;
  final String txnId;

  /// 用于结清垫付的金额，不会超过未结金额。
  final int settleCents;

  /// 收回 / 还款金额大于未结金额时的溢余。溢余按收入计入。
  final int surplusCents;

  /// 越大越可信：对方名称命中、金额完全一致。
  final int score;
  final int distanceHours;
}

/// 按金额 + 时间窗 + 对方找出可以结清垫付的候选流水。
///
/// 只匹配对外往来；内部垫付走资金转移补回，不在这里处理。同一个流水
/// 可以同时出现在多条欠条的候选里，由调用方做贪心去重。
List<AdvanceMatchCandidate> matchAdvances(
  LedgerView view, {
  Duration window = const Duration(days: 90),
}) {
  final candidates = <AdvanceMatchCandidate>[];
  for (final borrow in view.advances) {
    if (borrow.isInternal || borrow.isSettled || borrow.cancelled) continue;
    if (borrow.outstandingCents <= 0) continue;
    final isPayable = borrow.isPayable;
    final expectedDirection = isPayable
        ? Direction.outflow
        : Direction.inflow;
    final earliest = borrow.borrowedAt.subtract(const Duration(days: 1));
    final latest = (borrow.dueAt ?? borrow.borrowedAt.add(window)).add(
      const Duration(days: 30),
    );
    final party = _normalize(borrow.externalParty ?? '');
    for (final txn in view.txnsOf()) {
      if (!txn.isEffective ||
          txn.direction != expectedDirection ||
          txn.advanceId != null) {
        continue;
      }
      if (txn.occurredAt.isBefore(earliest) ||
          txn.occurredAt.isAfter(latest)) {
        continue;
      }
      final outstanding = borrow.outstandingCents;
      final text = _normalize('${txn.counterparty} ${txn.description}');
      final partyMatch = party.isNotEmpty && text.contains(party);
      final exact = txn.amountCents == outstanding;
      final surplus = txn.amountCents > outstanding;
      final partial = txn.amountCents < outstanding;
      if (partial && !partyMatch) continue;
      final settle = surplus ? outstanding : txn.amountCents;
      final gap = surplus ? txn.amountCents - outstanding : 0;
      final score = (exact ? 2 : (surplus ? 1 : 0)) + (partyMatch ? 2 : 0);
      candidates.add(
        AdvanceMatchCandidate(
          borrowId: borrow.id,
          txnId: txn.id,
          settleCents: settle,
          surplusCents: gap,
          score: score,
          distanceHours: txn.occurredAt.difference(borrow.borrowedAt).inHours
              .abs(),
        ),
      );
    }
  }
  candidates.sort((a, b) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    final byGap = b.surplusCents.compareTo(a.surplusCents);
    if (byGap != 0) return byGap;
    return a.distanceHours.compareTo(b.distanceHours);
  });
  return candidates;
}

String _normalize(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[\s，,。.;；:：、()（）\-_/\\]'), '');
