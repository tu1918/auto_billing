// 修改分类弹层「点没有子项的类目直接确认并关闭」验收：在 iPhone 17 模拟器上
// 跑真实渲染，确认叶子类目直接返回、带子项的大类只展开二级。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/model/category.dart';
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

LedgerView _view() => const LedgerView(
  accounts: [],
  txns: [],
  groups: [],
  pending: [],
  gaps: [],
  borrows: [],
  balancesCents: {},
  netInvestedCents: {},
  categories: CategoryTree(nodes: builtInCategories),
);

String _choiceText(TxnClassificationChoice? choice) {
  if (choice == null) return '取消';
  return '${choice.flow.name}|${choice.categoryId ?? '-'}|'
      '${choice.clearCategory}|${choice.action.name}';
}

class _SheetHost extends StatefulWidget {
  const _SheetHost();

  @override
  State<_SheetHost> createState() => _SheetHostState();
}

class _SheetHostState extends State<_SheetHost> {
  String _result = '无';

  Future<void> _open() async {
    final choice = await showTxnClassificationChoice(
      context,
      view: _view(),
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('修改分类弹层叶子类目直接确认并关闭（iPhone 17）', (tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: buildLedgerTheme(), home: const _SheetHost()),
    );
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('open-classification-sheet')));
    await settle(tester);
    expect(find.text('修改分类'), findsOneWidget);

    // 带子项的大类只展开二级，不关弹层。
    await tester.tap(find.text('餐饮'));
    await settle(tester);
    expect(find.text('修改分类'), findsOneWidget);
    expect(find.text('午餐'), findsOneWidget);

    // 没有子项的子类直接确认并退出弹层。
    await tester.tap(find.text('午餐'));
    await settle(tester);
    expect(find.text('修改分类'), findsNothing);
    expect(
      find.text('结果：expense|cat:expense.food.lunch|false|applyFlow'),
      findsOneWidget,
    );
  });

  testWidgets('修改分类弹层点未分类直接确认并关闭（iPhone 17）', (tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: buildLedgerTheme(), home: const _SheetHost()),
    );
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('open-classification-sheet')));
    await settle(tester);
    await tester.tap(find.text('未分类'));
    await settle(tester);

    expect(find.text('修改分类'), findsNothing);
    expect(find.text('结果：expense|-|true|applyFlow'), findsOneWidget);
  });
}
