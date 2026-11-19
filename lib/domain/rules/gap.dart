import '../model/ledger_view.dart';
import '../model/op.dart';

/// 一条对账用的银行存款余额快照，以及同刻的推算余额。
typedef SmsBalanceCheck = ({
  int smsCents,
  int derivedCents,
  DateTime at,
});

/// 只报两种能判定的缺口：银行余额对不上，以及账单覆盖区间里整天没有流水。
List<Gap> detectGaps({
  required List<Txn> txns,
  required Map<String, SmsBalanceCheck> smsChecks,
  required List<ImportBatchRecorded> batches,
  bool reportNoData = true,
}) {
  final gaps = <Gap>[];

  for (final entry in smsChecks.entries) {
    final check = entry.value;
    if (check.derivedCents == check.smsCents) continue;
    gaps.add(
      Gap(
        accountId: entry.key,
        day: DateTime(check.at.year, check.at.month, check.at.day),
        kind: GapKind.balanceMismatch,
        message: '短信余额 ${check.smsCents} 分与推算余额 ${check.derivedCents} 分不一致',
      ),
    );
  }

  // 初始化导入还没跑完时，还没导进来的日子看起来也像空白日；
  // 这时只报余额差，不报「整天无流水」。
  if (!reportNoData) return gaps;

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
