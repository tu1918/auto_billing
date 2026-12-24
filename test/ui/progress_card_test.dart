// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/budget.dart';
import 'package:flowledger/domain/model/budget_view.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/ui/widgets/progress_card.dart';

BudgetEnvelope _envelope({int advanceOccupiedCents = 0}) => BudgetEnvelope(
  planId: 'plan-1',
  period: BudgetPeriodUnit.month,
  periodStart: DateTime(2026, 12, 1),
  periodEnd: DateTime(2027, 1, 1),
  direction: PlanDirection.outflow,
  scope: BudgetScope.total,
  allocatedCents: 100000,
  actualCents: 20000,
  committedCents: 0,
  forecastCents: 0,
  rolloverPolicy: BudgetRolloverPolicy.none,
  advanceOccupiedCents: advanceOccupiedCents,
);

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(body: SizedBox(width: 320, child: child)),
);

/// 换一种呈现方式的示例：把进度文字放到卡片顶部，不画进度条。
final class _TopLabelLayout implements LedgerCardProgressLayout {
  const _TopLabelLayout();

  @override
  Widget present(
    BuildContext context,
    LedgerCardProgress progress,
    Widget content,
  ) => Column(
    children: [
      Text(
        'top:${switch (progress) {
          RatioCardProgress(:final label) => label ?? '',
          BudgetCardProgress() => 'budget',
        }}',
      ),
      content,
    ],
  );
}

void main() {
  testWidgets('默认呈现方式：卡片底部画比例进度条，右侧保留文字', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const LedgerProgressCard(
          key: ValueKey('card'),
          progress: RatioCardProgress(
            ratio: 0.4,
            label: '已攒 ¥ 400.00 / ¥ 1000.00',
          ),
          child: SizedBox(height: 48, child: Text('内容')),
        ),
      ),
    );

    expect(find.text('内容'), findsOneWidget);
    expect(find.text('已攒 ¥ 400.00 / ¥ 1000.00'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0.4);
    // 进度条在内容下方：卡片底部。
    expect(
      tester.getTopLeft(find.byType(LinearProgressIndicator)).dy,
      greaterThan(tester.getBottomLeft(find.text('内容')).dy),
    );
  });

  testWidgets('分段进度：支出预算沿用节奏分段条', (tester) async {
    await tester.pumpWidget(
      _wrap(
        LedgerProgressCard(
          progress: BudgetCardProgress(
            _envelope(advanceOccupiedCents: 30000),
            label: '¥ 200.00 / ¥ 700.00',
          ),
          child: const SizedBox(height: 48, child: Text('预算内容')),
        ),
      ),
    );

    expect(find.text('预算内容'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('budget-advance-occupied:plan-1')),
      findsOneWidget,
    );
    expect(find.text('¥ 200.00 / ¥ 700.00'), findsOneWidget);
  });

  testWidgets('进度为空时等同普通卡片', (tester) async {
    await tester.pumpWidget(
      _wrap(const LedgerProgressCard(child: Text('没有进度'))),
    );

    expect(find.text('没有进度'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('页面主题可以通过作用域注入别的进度呈现方式', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const LedgerCardProgressLayoutScope(
          layout: _TopLabelLayout(),
          child: LedgerProgressCard(
            progress: RatioCardProgress(ratio: 0.4, label: '40%'),
            child: Text('内容'),
          ),
        ),
      ),
    );

    expect(find.text('top:40%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
}
