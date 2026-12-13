// test/domain/plan_model_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/plan.dart';

void main() {
  test('PLM-01 规划规格完整往返，旧 JSON 按默认值恢复', () {
    final spec = PlanSpec(
      title: '明年项目',
      startAt: DateTime(2026, 12, 1, 15, 30),
      endAt: DateTime(2027, 9, 30),
      targetCents: 5000000,
      targetDirection: PlanTargetDirection.inflow,
      priority: PlanPriority.high,
      collect: PlanCollect.category,
      collectCategoryId: 'cat:expense.other',
    );
    expect(spec.startAt, DateTime(2026, 12, 1));
    final restored = PlanSpec.fromJson(spec.toJson());
    expect(restored.toJson(), spec.toJson());
    expect(restored.accumulates, isTrue);
    // 默认值不写进 JSON。
    expect(spec.toJson().containsKey('sinkingMode'), isFalse);

    final legacy = PlanSpec.fromJson(const {'title': '日本旅行'});
    expect(legacy.sinkingMode, isFalse);
    expect(legacy.priority, PlanPriority.normal);
    expect(legacy.collect, PlanCollect.none);
    expect(legacy.accumulates, isFalse);
  });

  test('PLM-02 标题非空，目标金额与方向同时出现且大于 0', () {
    expect(() => PlanSpec(title: ' '), throwsArgumentError);
    expect(
      () => PlanSpec(title: 'a', targetCents: 100),
      throwsArgumentError,
    );
    expect(
      () => PlanSpec(title: 'a', targetDirection: PlanTargetDirection.inflow),
      throwsArgumentError,
    );
    expect(
      () => PlanSpec(
        title: 'a',
        targetCents: 0,
        targetDirection: PlanTargetDirection.inflow,
      ),
      throwsArgumentError,
    );
    expect(
      () => PlanSpec(
        title: 'a',
        startAt: DateTime(2026, 2, 1),
        endAt: DateTime(2026, 1, 1),
      ),
      throwsArgumentError,
    );
  });

  test('PLM-03 提前留存的支出型必须有日期，每月计划留存只用于无截止日的攒钱型', () {
    expect(
      () => PlanSpec(
        title: 'a',
        targetCents: 100,
        targetDirection: PlanTargetDirection.outflow,
        sinkingMode: true,
      ),
      throwsArgumentError,
    );
    expect(
      () => PlanSpec(
        title: 'a',
        targetCents: 100,
        targetDirection: PlanTargetDirection.inflow,
        periodicSaveCents: 10,
        endAt: DateTime(2027, 1, 1),
      ),
      throwsArgumentError,
    );
    expect(
      () => PlanSpec(title: 'a', periodicSaveCents: 10),
      throwsArgumentError,
    );
    expect(
      () => PlanSpec(title: 'a', collect: PlanCollect.window),
      throwsArgumentError,
    );
    expect(
      () => PlanSpec(
        title: 'a',
        startAt: DateTime(2026, 12, 1),
        endAt: DateTime(2026, 12, 31),
        collect: PlanCollect.category,
      ),
      throwsArgumentError,
    );
  });

  test('PLM-04 展示阶段由今天推出', () {
    final spec = PlanSpec(
      title: '日本旅行',
      startAt: DateTime(2026, 12, 20),
      endAt: DateTime(2026, 12, 27),
    );
    final plan = Plan(id: 'p', spec: spec);
    expect(plan.phaseAt(DateTime(2026, 12, 1)), PlanPhase.upcoming);
    expect(plan.phaseAt(DateTime(2026, 12, 20)), PlanPhase.active);
    expect(plan.phaseAt(DateTime(2026, 12, 27)), PlanPhase.active);
    expect(plan.phaseAt(DateTime(2026, 12, 28)), PlanPhase.expired);
    final closed = Plan(id: 'p', spec: spec, closed: true);
    expect(closed.phaseAt(DateTime(2026, 12, 25)), PlanPhase.closed);
  });

  test('PLM-05 蓄水截止点：攒钱型取末日，提前留存的支出型取首日', () {
    final saving = PlanSpec(
      title: 'a',
      targetCents: 100,
      targetDirection: PlanTargetDirection.inflow,
      endAt: DateTime(2027, 3, 1),
    );
    expect(saving.fundingDeadline, DateTime(2027, 3, 1));
    expect(saving.accumulates, isTrue);

    final trip = PlanSpec(
      title: 'b',
      startAt: DateTime(2027, 1, 20),
      endAt: DateTime(2027, 1, 27),
      targetCents: 100,
      targetDirection: PlanTargetDirection.outflow,
      sinkingMode: true,
    );
    expect(trip.fundingDeadline, DateTime(2027, 1, 20));

    final direct = PlanSpec(
      title: 'c',
      startAt: DateTime(2027, 1, 20),
      endAt: DateTime(2027, 1, 27),
      targetCents: 100,
      targetDirection: PlanTargetDirection.outflow,
    );
    expect(direct.fundingDeadline, DateTime(2027, 1, 20));
    expect(direct.accumulates, isFalse);
  });
}