import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/rules/category_classify.dart';
import 'package:flowledger/ui/widgets/txn_edit_sheets.dart';

final _frequentSection = find.byKey(
  const ValueKey('category-frequent-section'),
);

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
  description: '测试',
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

Future<void> _pumpSheet(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TxnClassificationSheet(
          view: _view(),
          initialFlow: FlowKind.expense,
          initialCategoryId: null,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('修改分类弹层显示按流水统计的常用类目', (tester) async {
    await _pumpSheet(tester);

    expect(find.text('修改分类'), findsOneWidget);
    expect(_frequentSection, findsOneWidget);
    expect(
      find.descendant(of: _frequentSection, matching: find.text('早餐')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _frequentSection, matching: find.text('午餐')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _frequentSection, matching: find.text('工资')),
      findsNothing,
    );
  });

  testWidgets('切换到收入后常用区只显示收入类目', (tester) async {
    await _pumpSheet(tester);

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();

    expect(_frequentSection, findsOneWidget);
    expect(
      find.descendant(of: _frequentSection, matching: find.text('工资')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _frequentSection, matching: find.text('早餐')),
      findsNothing,
    );
  });
}
