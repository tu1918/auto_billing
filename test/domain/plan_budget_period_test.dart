import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/plan_budget.dart';

void main() {
  test('计划期间可以不设结束日：从开始日起一直有效', () {
    final period = PlanBudgetPeriod(start: DateTime(2026, 12, 20));
    expect(period.end, isNull);
    expect(period.isOpenEnded, isTrue);
    expect(period.containsDay(DateTime(2026, 12, 20)), isTrue);
    expect(period.containsDay(DateTime(2030, 1, 1)), isTrue);
    expect(period.containsDay(DateTime(2026, 12, 19)), isFalse);
  });

  test('不设结束日的父计划可以包含任意后续期间；不设结束日的子计划放不进有结束日的父计划', () {
    final open = PlanBudgetPeriod(start: DateTime(2026, 12, 1));
    final bounded = PlanBudgetPeriod(
      start: DateTime(2026, 12, 1),
      end: DateTime(2026, 12, 31),
    );
    expect(open.contains(bounded), isTrue);
    expect(bounded.contains(open), isFalse);
    expect(open.contains(PlanBudgetPeriod(start: DateTime(2027, 2, 1))), isTrue);
  });

  test('PlanBudgetPeriod JSON 往返保留不设结束日，旧数据仍按有结束日读', () {
    final open = PlanBudgetPeriod(start: DateTime(2026, 12, 20));
    expect(open.toJson().containsKey('end'), isFalse);
    expect(PlanBudgetPeriod.fromJson(open.toJson()).end, isNull);

    final legacy = PlanBudgetPeriod.fromJson({
      'start': DateTime(2026, 12, 1).toIso8601String(),
      'end': DateTime(2026, 12, 31).toIso8601String(),
    });
    expect(legacy.end, DateTime(2026, 12, 31));
  });

  test('有结束日时结束日不能早于开始日', () {
    expect(
      () => PlanBudgetPeriod(
        start: DateTime(2026, 12, 20),
        end: DateTime(2026, 12, 19),
      ),
      throwsArgumentError,
    );
  });
}
