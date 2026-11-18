import '../../domain/rules/advance_match.dart';
import '../session/ledger_session.dart';
import 'advances.dart';

final class AdvanceMatchReport {
  const AdvanceMatchReport({this.matched = 0, this.skipped = 0});

  final int matched;
  final int skipped;

  bool get isEmpty => matched == 0;
}

/// 自动把高可信的收回 / 还款流水挂到垫付上。
///
/// 只自动处理「金额完全一致」或「对方名称命中」的候选；溢余但对方对不上
/// 的只作为建议留在页面上，等用户确认。每条流水与每条欠条最多用一次。
final class AdvanceMatchUseCase {
  const AdvanceMatchUseCase({required this.session});

  final LedgerSession session;

  Future<AdvanceMatchReport> call({
    Duration window = const Duration(days: 90),
  }) async {
    final candidates = matchAdvances(session.view, window: window);
    if (candidates.isEmpty) return const AdvanceMatchReport();

    final usedBorrows = <String>{};
    final usedTxns = <String>{};
    final advances = AdvanceUseCase(session: session);
    var matched = 0;
    var skipped = 0;
    for (final candidate in candidates) {
      if (candidate.score < 2) continue;
      if (!usedBorrows.add(candidate.borrowId)) continue;
      if (!usedTxns.add(candidate.txnId)) {
        usedBorrows.remove(candidate.borrowId);
        continue;
      }
      try {
        await advances.settle(
          borrowId: candidate.borrowId,
          amountCents: candidate.settleCents,
          txnId: candidate.txnId,
        );
        matched++;
      } catch (_) {
        usedBorrows.remove(candidate.borrowId);
        usedTxns.remove(candidate.txnId);
        skipped++;
      }
    }
    return AdvanceMatchReport(matched: matched, skipped: skipped);
  }
}
