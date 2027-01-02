import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/rules/category_classify.dart';
import 'package:flowledger/ui/widgets/txn_edit_sheets.dart';

const _tree = CategoryTree(nodes: builtInCategories);

/// 带没有下级的大类，用来验证「没有子项就直接确认并关闭」。
const _treeWithLeafRoots = CategoryTree(
  nodes: [
    ...builtInCategories,
    Category(
      id: 'cat:expense.standalone',
      name: '独苗',
      kind: CategoryKind.expense,
      builtIn: true,
    ),
    Category(
      id: 'cat:income.standalone',
      name: '独苗收入',
      kind: CategoryKind.income,
      builtIn: true,
    ),
  ],
);

LedgerView _view({CategoryTree tree = _tree, List<Txn> txns = const []}) =>
    LedgerView(
      accounts: const [],
      txns: txns,
      groups: const [],
      pending: const [],
      gaps: const [],
      borrows: const [],
      balancesCents: const {},
      netInvestedCents: const {},
      categories: tree,
    );

Txn _txn(String id) => Txn(
  id: id,
  occurredAt: DateTime(2026, 12, 9, 12),
  amountCents: 1000,
  direction: Direction.outflow,
  counterparty: '某商户',
  description: '测试',
  externalId: null,
  accountId: null,
  status: TxnStatus.ok,
  flow: FlowKind.expense,
  sources: const {TxnSource.manual},
  groupId: null,
  rawId: 'raw-$id',
  rowIndex: 0,
  categoryId: 'cat:expense.food.breakfast',
);

String _choiceText(TxnClassificationChoice? choice) {
  if (choice == null) return '取消';
  return '${choice.flow.name}|${choice.categoryId ?? '-'}|'
      '${choice.clearCategory}|${choice.action.name}';
}

class _SheetHost extends StatefulWidget {
  const _SheetHost({required this.view});

  final LedgerView view;

  @override
  State<_SheetHost> createState() => _SheetHostState();
}

class _SheetHostState extends State<_SheetHost> {
  String _result = '无';

  Future<void> _open() async {
    final choice = await showTxnClassificationChoice(
      context,
      view: widget.view,
      initialFlow: FlowKind.expense,
      initialCategoryId: null,
    );
    if (!mounted) return;
    setState(() => _result = _choiceText(choice));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              key: const ValueKey('open-classification-sheet'),
              onPressed: _open,
              child: const Text('打开修改分类'),
            ),
            Text('结果：$_result'),
          ],
        ),
      ),
    );
  }
}

Future<void> _pumpSheet(
  WidgetTester tester, {
  CategoryTree tree = _tree,
  List<Txn> txns = const [],
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: _SheetHost(
        view: _view(tree: tree, txns: txns),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open-classification-sheet')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('点没有子项的类目直接确认并关闭修改分类弹层', (tester) async {
    await _pumpSheet(tester, tree: _treeWithLeafRoots);

    await tester.tap(find.text('独苗'));
    await tester.pumpAndSettle();

    expect(find.text('修改分类'), findsNothing);
    expect(
      find.text('结果：expense|cat:expense.standalone|false|applyFlow'),
      findsOneWidget,
    );
  });

  testWidgets('点有子项的大类只展开二级，弹层不关闭，可再按确定选大类', (tester) async {
    await _pumpSheet(tester);

    await tester.tap(find.text('餐饮'));
    await tester.pumpAndSettle();

    expect(find.text('修改分类'), findsOneWidget);
    expect(find.text('午餐'), findsOneWidget);
    expect(find.text('结果：无'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pumpAndSettle();

    expect(find.text('修改分类'), findsNothing);
    expect(
      find.text('结果：expense|cat:expense.food|false|applyFlow'),
      findsOneWidget,
    );
  });

  testWidgets('展开二级后点没有子项的子类直接确认并关闭修改分类弹层', (tester) async {
    await _pumpSheet(tester);

    await tester.tap(find.text('餐饮'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('午餐'));
    await tester.pumpAndSettle();

    expect(find.text('修改分类'), findsNothing);
    expect(
      find.text('结果：expense|cat:expense.food.lunch|false|applyFlow'),
      findsOneWidget,
    );
  });

  testWidgets('点常用区里没有子项的类目直接确认并关闭修改分类弹层', (tester) async {
    await _pumpSheet(tester, txns: [_txn('breakfast-0')]);

    await tester.tap(find.text('早餐'));
    await tester.pumpAndSettle();

    expect(find.text('修改分类'), findsNothing);
    expect(
      find.text('结果：expense|cat:expense.food.breakfast|false|applyFlow'),
      findsOneWidget,
    );
  });

  testWidgets('点未分类直接确认并关闭修改分类弹层，返回清空类目', (tester) async {
    await _pumpSheet(tester);

    await tester.tap(find.text('未分类'));
    await tester.pumpAndSettle();

    expect(find.text('修改分类'), findsNothing);
    expect(find.text('结果：expense|-|true|applyFlow'), findsOneWidget);
  });

  testWidgets('切到收入后点没有子项的类目，按收入直接确认并关闭', (tester) async {
    await _pumpSheet(tester, tree: _treeWithLeafRoots);

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('独苗收入'));
    await tester.pumpAndSettle();

    expect(find.text('修改分类'), findsNothing);
    expect(
      find.text('结果：income|cat:income.standalone|false|applyFlow'),
      findsOneWidget,
    );
  });
}
