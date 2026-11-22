import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/rules/recurrence.dart';

void main() {
  test('RC-01 每月 31 日短期月份落到月末，下月恢复锚定日', () {
    final anchor = DateTime(2027, 1, 31, 9, 30);
    const spec = RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month);
    expect(occurrenceAt(anchor, 1, spec), DateTime(2027, 2, 28, 9, 30));
    expect(occurrenceAt(anchor, 2, spec), DateTime(2027, 3, 31, 9, 30));
  });

  test('RC-02 每 3 个月、每半年和每年按日历月推进', () {
    final anchor = DateTime(2026, 8, 31, 12);
    expect(
      occurrenceAt(
        anchor,
        1,
        const RecurrenceSpec(interval: 3, unit: RecurrenceUnit.month),
      ),
      DateTime(2026, 11, 30, 12),
    );
    expect(
      occurrenceAt(
        anchor,
        1,
        const RecurrenceSpec(interval: 6, unit: RecurrenceUnit.month),
      ),
      DateTime(2027, 2, 28, 12),
    );
    expect(
      occurrenceAt(
        anchor,
        1,
        const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.year),
      ),
      DateTime(2027, 8, 31, 12),
    );
  });

  test('RC-03 周规则按本地星期推进', () {
    final anchor = DateTime(2026, 11, 2, 8);
    const spec = RecurrenceSpec(interval: 2, unit: RecurrenceUnit.week);
    expect(occurrenceAt(anchor, 1, spec), DateTime(2026, 11, 16, 8));
  });

  test('RC-04 区间左闭右开', () {
    final values = occurrencesBetween(
      anchor: DateTime(2026, 11, 5, 9),
      spec: const RecurrenceSpec(interval: 1, unit: RecurrenceUnit.month),
      start: DateTime(2026, 12, 5, 9),
      end: DateTime(2027, 2, 5, 9),
    );
    expect(values, [DateTime(2026, 12, 5, 9), DateTime(2027, 1, 5, 9)]);
  });
}
