// 修改分类弹层「常用」区验收：在 iPhone 17 模拟器上跑真实渲染，
// 确认按流水统计的常用类目显示在类目列表上方，并随支出 / 收入切换。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/rules/category_classify.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/txn_edit_sheets.dart';
import 'package:integration_test/integration_test.dart';

Future<void> settle(WidgetTester tester, {int ms = 500}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Txn _txn(
  String id, {
  required String categoryId,
  FlowKind flow = FlowKind.expense,
}) => Txn(
  id: id,
  occurredAt: DateTime(2026, 12, 9, 12),
  amountCents: 1000,
  direction: flow == FlowKind.income ? Direction.inflow : Direction.outflow,
  counterparty: '某商户',
  description: '验收',
  externalId: null,
  accountId: null,
  status: TxnStatus.ok,
  flow: flow,
  sources: const {TxnSource.manual},
  groupId: null,
  rawId: 'raw-$id',
  rowIndex: 0,
  categoryId: categoryId,
);

LedgerView _view() => LedgerView(
  accounts: const [],
  txns: [
    for (var i = 0; i < 3; i++)
      _txn('breakfast-$i', categoryId: 'cat:expense.food.breakfast'),
    _txn('lunch', categoryId: 'cat:expense.food.lunch'),
    for (var i = 0; i < 2; i++)
      _txn('salary-$i', categoryId: 'cat:income.salary', flow: FlowKind.income),
  ],
  groups: const [],
  pending: const [],
  gaps: const [],
  borrows: const [],
  balancesCents: const {},
  netInvestedCents: const {},
  categories: const CategoryTree(nodes: builtInCategories),
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('修改分类弹层常用区（iPhone 17）', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: Scaffold(
          body: TxnClassificationSheet(
            view: _view(),
            initialFlow: FlowKind.expense,
            initialCategoryId: null,
          ),
        ),
      ),
    );
    await settle(tester);

    expect(find.text('修改分类'), findsOneWidget);
    expect(find.byKey(const ValueKey('category-frequent-section')), findsOneWidget);
    expect(find.text('早餐'), findsWidgets);
    expect(find.text('午餐'), findsWidgets);
    expect(find.text('工资'), findsNothing);

    await tester.tap(find.text('收入'));
    await settle(tester);

    expect(find.byKey(const ValueKey('category-frequent-section')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('category-frequent-section')),
        matching: find.text('工资'),
      ),
      findsOneWidget,
    );
    expect(find.text('早餐'), findsNothing);
  });
}
