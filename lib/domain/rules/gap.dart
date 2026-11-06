import '../model/ledger_view.dart';
import '../model/op.dart';

/// 只报两种能判定的缺口：银行余额对不上，以及账单覆盖区间里整天没有流水。
List<Gap> detectGaps({
  required List<Txn> txns,
  required Map<String, int> balances,
  required Map<String, ({int cents, DateTime at})> smsBalances,
  required List<ImportBatchRecorded> batches,
}) {
  final gaps = <Gap>[];

  for (final entry in smsBalances.entries) {
    final derived = balances[entry.key];
    if (derived == null || derived == entry.value.cents) continue;
    gaps.add(
      Gap(
        accountId: entry.key,
        day: DateTime(
          entry.value.at.year,
          entry.value.at.month,
          entry.value.at.day,
        ),
        kind: GapKind.balanceMismatch,
        message: '短信余额 ${entry.value.cents} 分与推算余额 $derived 分不一致',
      ),
    );
  }

  final coveredDays = <DateTime>{
    for (final txn in txns)
      DateTime(txn.occurredAt.year, txn.occurredAt.month, txn.occurredAt.day),
  };

  for (final batch in batches) {
    if (batch.rejectedReason != null) continue;
    var day = DateTime(
      batch.rangeStart.year,
      batch.rangeStart.month,
      batch.rangeStart.day,
    );
    final last = DateTime(
      batch.rangeEnd.year,
      batch.rangeEnd.month,
      batch.rangeEnd.day,
    );
    while (!day.isAfter(last)) {
      if (!coveredDays.contains(day)) {
        gaps.add(
          Gap(
            accountId: '',
            day: day,
            kind: GapKind.noData,
            message: '${day.year}-${day.month}-${day.day} 没有任何流水，可能漏了',
          ),
        );
      }
      day = day.add(const Duration(days: 1));
    }
  }

  gaps.sort((a, b) {
    final byDay = a.day.compareTo(b.day);
    return byDay != 0 ? byDay : a.kind.index.compareTo(b.kind.index);
  });
  return gaps;
}
