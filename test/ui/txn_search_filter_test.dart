import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/txn_filter.dart';
import 'package:flowledger/ui/widgets/txn_search_filter_sheet.dart';

Txn txn({
  required String id,
  int amountCents = 1200,
  FlowKind flow = FlowKind.expense,
  Set<TxnSource> sources = const {TxnSource.sms},
  DateTime? at,
}) => Txn(
  id: id,
  accountId: 'acct:零钱',
  occurredAt: at ?? DateTime(2026, 11, 9, 12),
  amountCents: amountCents,
  direction: flow == FlowKind.expense ? Direction.outflow : Direction.inflow,
  counterparty: '商户$id',
  description: '说明$id',
  externalId: null,
  status: TxnStatus.ok,
  flow: flow,
  sources: sources,
  groupId: null,
  rawId: 'r$id',
  rowIndex: 0,
);

Future<TxnFilterController> openSheet(
  WidgetTester tester, {
  TxnFilterController? controller,
}) async {
  final target = controller ?? TxnFilterController();
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLedgerTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              key: const ValueKey('open-sheet'),
              onPressed: () => showTxnSearchFilterSheet(
                context,
                controller: target,
                categories: LedgerView.empty().categories,
                now: DateTime(2026, 11, 9, 12),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open-sheet')));
  await tester.pumpAndSettle();
  return target;
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  final categories = LedgerView.empty().categories;
  final now = DateTime(2026, 11, 9, 12);

  group('TxnFilter 详细搜索条件', () {
    test('按收支类型过滤', () {
      final expense = txn(id: 'e');
      final income = txn(id: 'i', flow: FlowKind.income);
      const filter = TxnFilter(flows: {FlowKind.income});
      expect(filter.matches(income, categories, now: now), isTrue);
      expect(filter.matches(expense, categories, now: now), isFalse);
    });

    test('按金额区间过滤，区间两端都包含', () {
      final small = txn(id: 's', amountCents: 1200);
      final mid = txn(id: 'm', amountCents: 5000);
      final big = txn(id: 'b', amountCents: 20000);
      const filter = TxnFilter(minAmountCents: 5000, maxAmountCents: 20000);
      expect(filter.matches(small, categories, now: now), isFalse);
      expect(filter.matches(mid, categories, now: now), isTrue);
      expect(filter.matches(big, categories, now: now), isTrue);
    });

    test('按账单来源过滤，多个来源命中其一即可', () {
      final sms = txn(id: 's', sources: const {TxnSource.sms});
      final manual = txn(id: 'm', sources: const {TxnSource.manual});
      const filter = TxnFilter(sources: {TxnSource.sms, TxnSource.notify});
      expect(filter.matches(sms, categories, now: now), isTrue);
      expect(filter.matches(manual, categories, now: now), isFalse);
    });

    test('今年 / 去年区间按自然年计算', () {
      final thisYearTxn = txn(id: 'a', at: DateTime(2026, 3, 1, 10));
      final lastYearTxn = txn(id: 'b', at: DateTime(2025, 12, 31, 10));
      const thisYear = TxnFilter(preset: TxnRangePreset.thisYear);
      const lastYear = TxnFilter(preset: TxnRangePreset.lastYear);
      expect(thisYear.matches(thisYearTxn, categories, now: now), isTrue);
      expect(thisYear.matches(lastYearTxn, categories, now: now), isFalse);
      expect(lastYear.matches(lastYearTxn, categories, now: now), isTrue);
      expect(lastYear.matches(thisYearTxn, categories, now: now), isFalse);
    });

    test('activeCount 计入收支类型、金额与来源', () {
      final controller = TxnFilterController();
      controller.setFlows({FlowKind.expense});
      controller.setAmountRange(minCents: 100, maxCents: 2000);
      controller.setSources({TxnSource.sms});
      expect(controller.activeCount, 3);
      controller.reset();
      expect(controller.activeCount, 0);
    });
  });

  group('搜索页详细筛选面板', () {
    testWidgets('点开筛选面板显示全部筛选维度', (tester) async {
      await openSheet(tester);
      expect(
        find.byKey(const ValueKey('txn-search-filter-sheet')),
        findsOneWidget,
      );
      expect(find.text('收支类型'), findsOneWidget);
      expect(find.text('时间'), findsOneWidget);
      expect(find.text('分类'), findsOneWidget);
      expect(find.text('金额'), findsOneWidget);
      expect(find.text('平台'), findsOneWidget);
      expect(find.text('账单来源'), findsOneWidget);
      for (final key in [
        'txn-search-filter-flow',
        'txn-search-filter-time',
        'txn-search-filter-category',
        'txn-search-filter-platform',
        'txn-search-filter-source',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget);
      }
      expect(
        find.byKey(const ValueKey('txn-search-filter-reset')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('txn-search-filter-confirm')),
        findsOneWidget,
      );
    });

    testWidgets('收支类型为多选下拉，可连续勾选两项后一起确认', (tester) async {
      final controller = await openSheet(tester);

      await tester.tap(find.byKey(const ValueKey('txn-search-filter-flow')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('支出').last);
      await tester.pumpAndSettle();
      // 多选下拉点一项不收起，继续勾下一项。
      await tester.tap(find.text('收入').last);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(8, 8));
      await tester.pumpAndSettle();

      expect(find.text('支出、收入'), findsOneWidget);
      // 未确认前不改动当前生效的条件。
      expect(controller.filter.flows, isEmpty);

      await tester.tap(
        find.byKey(const ValueKey('txn-search-filter-confirm')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('txn-search-filter-sheet')),
        findsNothing,
      );
      expect(controller.filter.flows, {FlowKind.expense, FlowKind.income});
    });

    testWidgets('金额区间在确认时写回，未确认前不生效', (tester) async {
      final controller = await openSheet(tester);

      final minField = find.byKey(const ValueKey('txn-search-filter-min'));
      await tester.ensureVisible(minField);
      await tester.enterText(minField, '10');
      await tester.pumpAndSettle();

      expect(controller.filter.minAmountCents, isNull);

      await tester.tap(
        find.byKey(const ValueKey('txn-search-filter-confirm')),
      );
      await tester.pumpAndSettle();
      expect(controller.filter.minAmountCents, 1000);
    });

    testWidgets('最低金额大于最高金额时给出提示并禁用确认', (tester) async {
      await openSheet(tester);
      final minField = find.byKey(const ValueKey('txn-search-filter-min'));
      final maxField = find.byKey(const ValueKey('txn-search-filter-max'));
      await tester.ensureVisible(minField);
      await tester.enterText(minField, '300');
      await tester.ensureVisible(maxField);
      await tester.enterText(maxField, '100');
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('txn-search-filter-amount-error')),
        findsOneWidget,
      );
      final confirm = tester.widget<FilledButton>(
        find.byKey(const ValueKey('txn-search-filter-confirm')),
      );
      expect(confirm.onPressed, isNull);

      await tester.enterText(maxField, '500');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('txn-search-filter-amount-error')),
        findsNothing,
      );
    });

    testWidgets('重置清空条件但保留搜索词', (tester) async {
      final controller = TxnFilterController(
        initialFilter: const TxnFilter(
          flows: {FlowKind.expense},
          minAmountCents: 500,
          sources: {TxnSource.sms},
          preset: TxnRangePreset.thisYear,
          query: '便利店',
        ),
      );
      await openSheet(tester, controller: controller);
      await tester.tap(
        find.byKey(const ValueKey('txn-search-filter-reset')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('txn-search-filter-confirm')),
      );
      await tester.pumpAndSettle();

      expect(controller.filter.flows, isEmpty);
      expect(controller.filter.sources, isEmpty);
      expect(controller.filter.minAmountCents, isNull);
      expect(controller.filter.preset, TxnRangePreset.all);
      expect(controller.filter.query, '便利店');
    });

    testWidgets('分类走下拉选择，选完回到面板', (tester) async {
      final controller = await openSheet(tester);
      await tapVisible(
        tester,
        find.byKey(const ValueKey('txn-search-filter-category')),
      );
      await tester.tap(find.text('未分类').last);
      await tester.pumpAndSettle();
      expect(find.text('未分类'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('txn-search-filter-confirm')),
      );
      await tester.pumpAndSettle();
      expect(controller.filter.categoryId, TxnFilter.uncategorizedCategoryId);
    });
  });
}