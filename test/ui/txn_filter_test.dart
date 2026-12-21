import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/rules/report.dart';
import 'package:flowledger/ui/txn_filter.dart';

void main() {
  test('报表周期单位固定为月', () {
    final now = DateTime(2026, 11, 10, 12);

    final all = const TxnFilter().reportPeriodAt(
      now,
      earliest: DateTime(2026, 8, 14),
    );
    expect(all.unit, ReportPeriodUnit.month);
    expect(all.start, DateTime(2026, 8, 1));
    expect(all.end, DateTime(2026, 12, 1));

    final thisMonth = const TxnFilter(preset: TxnRangePreset.thisMonth)
        .reportPeriodAt(now);
    expect(thisMonth.unit, ReportPeriodUnit.month);
    expect(thisMonth.start, DateTime(2026, 11, 1));
    expect(thisMonth.end, DateTime(2026, 12, 1));

    final custom = TxnFilter(
      preset: TxnRangePreset.custom,
      customRange: DateTimeRange(
        start: DateTime(2026, 8, 14),
        end: DateTime(2026, 11, 10, 23, 59, 59, 999),
      ),
    ).reportPeriodAt(now);
    expect(custom.unit, ReportPeriodUnit.month);
    expect(custom.start, DateTime(2026, 8, 14));
    expect(custom.end, DateTime(2026, 11, 11));
    expect(const TxnFilter().trendPointsFor(custom), 6);
  });
}
