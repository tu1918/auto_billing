// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/budget_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/budget_pace_bar.dart';

BudgetEnvelope _envelope({
  required int allocatedCents,
  int actualCents = 0,
  int daysRemaining = 30,
  int? dailyPaceCents,
  int reservedForPlansCents = 0,
}) => BudgetEnvelope(
  planId: 'budget:life',
  period: BudgetPeriodUnit.month,
  periodStart: DateTime(2026, 11, 1),
  periodEnd: DateTime(2026, 12, 1),
  direction: PlanDirection.outflow,
  scope: BudgetScope.total,
  allocatedCents: allocatedCents,
  actualCents: actualCents,
  committedCents: 0,
  forecastCents: 0,
  rolloverPolicy: BudgetRolloverPolicy.none,
  daysRemaining: daysRemaining,
  reservedForPlansCents: reservedForPlansCents,
  dailyPaceCents: dailyPaceCents,
);

ThemeData _theme(ThemeBudgetBar? budgetBar) => buildLedgerTheme(
  Brightness.light,
  ThemeTokens(
    id: 'test',
    name: '测试',
    version: 1,
    light: const ThemePalette(seed: 0xFF123E35),
    budgetBar: budgetBar,
  ),
);

Widget _wrap(Widget child, {ThemeBudgetBar? budgetBar}) => MaterialApp(
  theme: _theme(budgetBar),
  home: Scaffold(body: child),
);

void main() {
  budgetBarThemeOverrideTests();
  testWidgets('未启用节奏且无垫付占用时退回单段底色条', (tester) async {
    final envelope = _envelope(allocatedCents: 200000);
    await tester.pumpWidget(
      _wrap(BudgetPaceBar(key: const ValueKey('bar'), envelope: envelope)),
    );
    final row = tester.widget<Row>(
      find.descendant(
        of: find.byKey(const ValueKey('bar')),
        matching: find.byType(Row),
      ),
    );
    final flexes = row.children
        .cast<Expanded>()
        .map((expanded) => expanded.flex)
        .toList();
    expect(flexes, [200000]);
  });

  testWidgets('节奏条按固定/缓冲四段着色', (tester) async {
    // ¥2000 预算、¥50/天节奏 → 固定 ¥1500 + 缓冲 ¥500。
    // 实际花 ¥1200：固定内已用 ¥1200、剩余 ¥300、缓冲未动 ¥500。
    final envelope = _envelope(
      allocatedCents: 200000,
      actualCents: 120000,
      dailyPaceCents: 5000,
    );
    expect(envelope.fixedBudgetCents, 150000);
    await tester.pumpWidget(
      _wrap(BudgetPaceBar(key: const ValueKey('bar'), envelope: envelope)),
    );
    final row = tester.widget<Row>(
      find.descendant(
        of: find.byKey(const ValueKey('bar')),
        matching: find.byType(Row),
      ),
    );
    final flexes = row.children
        .cast<Expanded>()
        .map((expanded) => expanded.flex)
        .toList();
    // 蓝(固定已用) 白(固定剩余) 绿(缓冲剩余)，黄段为 0 不渲染。
    expect(flexes, [120000, 30000, 50000]);
  });

  testWidgets('占用缓冲时出现黄色段', (tester) async {
    // 实际花 ¥1700：固定 ¥1500 全部用完，占用缓冲 ¥200，缓冲剩 ¥300。
    final envelope = _envelope(
      allocatedCents: 200000,
      actualCents: 170000,
      dailyPaceCents: 5000,
    );
    await tester.pumpWidget(
      _wrap(BudgetPaceBar(key: const ValueKey('bar'), envelope: envelope)),
    );
    final row = tester.widget<Row>(
      find.descendant(
        of: find.byKey(const ValueKey('bar')),
        matching: find.byType(Row),
      ),
    );
    final flexes = row.children
        .cast<Expanded>()
        .map((expanded) => expanded.flex)
        .toList();
    expect(flexes, [150000, 20000, 30000]);
  });

  testWidgets('超支时末尾追加溢出段', (tester) async {
    // 实际花 ¥2100：固定 + 缓冲全部用完，溢出 ¥100 用 error 色。
    final envelope = _envelope(
      allocatedCents: 200000,
      actualCents: 210000,
      dailyPaceCents: 5000,
    );
    await tester.pumpWidget(
      _wrap(BudgetPaceBar(key: const ValueKey('bar'), envelope: envelope)),
    );
    final row = tester.widget<Row>(
      find.descendant(
        of: find.byKey(const ValueKey('bar')),
        matching: find.byType(Row),
      ),
    );
    final children = row.children.cast<Expanded>();
    final flexes = children.map((expanded) => expanded.flex).toList();
    expect(flexes, [150000, 50000, 10000]);
    final overflowColor = (children.last.child as ColoredBox).color;
    expect(overflowColor, _theme(null).colorScheme.error);
  });

  test('LedgerBudgetBarColors.from 覆盖缺省段并区分亮暗', () {
    final light = LedgerBudgetBarColors.from(null, dark: false);
    expect(light.spentFixed, const Color(0xFF3B82C4));
    final dark = LedgerBudgetBarColors.from(null, dark: true);
    expect(dark.spentFixed, const Color(0xFF6FA8D8));

    final override = LedgerBudgetBarColors.from(
      const ThemeBudgetBar(spentFixed: 0xFF111111),
      dark: false,
    );
    expect(override.spentFixed, const Color(0xFF111111));
    // 未覆盖的段回落到亮色默认。
    expect(override.leftFixed, light.leftFixed);
    expect(override.spentBuffer, light.spentBuffer);
    expect(override.leftBuffer, light.leftBuffer);
  });
  testWidgets('分段进度条撑满条高，不会压成 0 高看不见', (tester) async {
    // ¥2000 预算、¥50/天节奏 → 固定 ¥1500 + 缓冲 ¥500；实际花 ¥1200。
    final envelope = _envelope(
      allocatedCents: 200000,
      actualCents: 120000,
      dailyPaceCents: 5000,
    );
    await tester.pumpWidget(
      _wrap(
        SizedBox(
          width: 240,
          child: BudgetPaceBar(key: const ValueKey('bar'), envelope: envelope),
        ),
      ),
    );
    final bar = find.byKey(const ValueKey('bar'));
    expect(tester.getSize(bar).height, 6);
    final segments = find.descendant(
      of: bar,
      matching: find.byType(ColoredBox),
    );
    expect(segments, findsNWidgets(3));
    for (final element in segments.evaluate()) {
      expect(element.size!.height, 6);
    }
  });
}

void budgetBarThemeOverrideTests() {
  testWidgets('主题 budgetBar 覆盖生效，进度条颜色跟随配置', (tester) async {
    final budgetBar = const ThemeBudgetBar(
      spentFixed: 0xFF010101,
      leftFixed: 0xFF020202,
      spentBuffer: 0xFF030303,
      leftBuffer: 0xFF040404,
    );
    // 实际花 ¥1200：固定已用 / 固定剩余 / 缓冲剩余 三段。
    final envelope = _envelope(
      allocatedCents: 200000,
      actualCents: 120000,
      dailyPaceCents: 5000,
    );
    await tester.pumpWidget(
      _wrap(
        BudgetPaceBar(key: const ValueKey('bar'), envelope: envelope),
        budgetBar: budgetBar,
      ),
    );
    final row = tester.widget<Row>(
      find.descendant(
        of: find.byKey(const ValueKey('bar')),
        matching: find.byType(Row),
      ),
    );
    final colors = row.children
        .cast<Expanded>()
        .map((expanded) => (expanded.child as ColoredBox).color)
        .toList();
    expect(colors, [
      const Color(0xFF010101), // spentFixed 覆盖生效
      const Color(0xFF020202), // leftFixed 覆盖生效
      const Color(0xFF040404), // leftBuffer 覆盖生效
    ]);
  });
}
