// 类目弹层「常用」区验收：在 iPhone 17 模拟器上跑真实渲染，按流水笔数
// 展示最常用的 5 个支出类目 / 收入类目，点常用项只选中、按「确定」才回传。
// 每到取景点写 <Documents>/shots/<name>.ready，宿主机用 simctl 截图。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/category_usage.dart';
import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/model/draft.dart';
import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/domain/rules/category_classify.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/category_picker_sheet.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

Future<void> settle(WidgetTester tester, {int rounds = 4, int ms = 350}) async {
  await tester.runAsync(
    () => Future<void>.delayed(Duration(milliseconds: ms)),
  );
  for (var i = 0; i < rounds; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> shot(WidgetTester tester, String name) async {
  await settle(tester, rounds: 6);
  await tester.runAsync(() async {
    final dir = Directory(
      '${(await getApplicationDocumentsDirectory()).path}/shots',
    );
    await dir.create(recursive: true);
    final ready = File('${dir.path}/$name.ready');
    final done = File('${dir.path}/$name.done');
    if (await done.exists()) await done.delete();
    if (await ready.exists()) await ready.delete();
    await ready.writeAsString('go');
    final sw = Stopwatch()..start();
    while (!await done.exists() && sw.elapsed.inSeconds < 120) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    if (!await done.exists()) {
      throw StateError('host did not capture screenshot: $name');
    }
    stdout.writeln('[shot] captured $name');
  });
}

Txn _txn(
  int index, {
  FlowKind flow = FlowKind.expense,
  String? categoryId,
  DateTime? at,
}) => Txn(
  id: 'tour-$index',
  accountId: null,
  occurredAt: at ?? DateTime(2026, 12, 1, 12),
  amountCents: 1000 + index,
  direction: flow == FlowKind.income ? Direction.inflow : Direction.outflow,
  counterparty: '商户$index',
  description: '验收',
  externalId: null,
  status: TxnStatus.ok,
  flow: flow,
  sources: const {TxnSource.manual},
  groupId: null,
  rawId: 'raw-$index',
  rowIndex: index,
  categoryId: categoryId,
);

LedgerView _view() {
  var index = 0;
  Txn many(String categoryId, {FlowKind flow = FlowKind.expense}) {
    return _txn(
      index++,
      flow: flow,
      categoryId: categoryId,
      at: DateTime(2026, 12, 1).add(Duration(hours: index)),
    );
  }

  return LedgerView(
    accounts: const [],
    txns: [
      for (var i = 0; i < 8; i++) many('cat:expense.food.breakfast'),
      for (var i = 0; i < 6; i++) many('cat:expense.food.lunch'),
      for (var i = 0; i < 4; i++) many('cat:expense.transport.taxi'),
      for (var i = 0; i < 3; i++) many('cat:expense.housing.rent'),
      for (var i = 0; i < 2; i++) many('cat:expense.shopping.clothing'),
      many('cat:expense.transport.transit'),
      many('cat:income.salary', flow: FlowKind.income),
      _txn(999),
    ],
    groups: const [],
    pending: const [],
    gaps: const [],
    borrows: const [],
    balancesCents: const {},
    netInvestedCents: const {},
    categories: const CategoryTree(nodes: builtInCategories),
  );
}

class _PickerHost extends StatefulWidget {
  const _PickerHost({required this.view});

  final LedgerView view;

  @override
  State<_PickerHost> createState() => _PickerHostState();
}

class _PickerHostState extends State<_PickerHost> {
  String _result = '无';

  Future<void> _open(CategoryKind kind) async {
    final choice = await showCategoryPicker(
      context,
      tree: widget.view.categories,
      kind: kind,
      frequentCategoryIds: frequentCategoryIdsOf(widget.view, kind: kind),
    );
    if (!mounted) return;
    setState(() {
      _result = choice == null
          ? '取消'
          : '${choice.id} / clear=${choice.clear}';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FilledButton(
              key: const ValueKey('open-expense'),
              onPressed: () => _open(CategoryKind.expense),
              child: const Text('打开支出类目'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('open-income'),
              onPressed: () => _open(CategoryKind.income),
              child: const Text('打开收入类目'),
            ),
            const SizedBox(height: 12),
            Text('结果：$_result'),
          ],
        ),
      ),
    );
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('类目弹层常用区（iPhone 17）', (tester) async {
    final view = _view();
    expect(frequentCategoryIdsOf(view, kind: CategoryKind.expense), [
      'cat:expense.food.breakfast',
      'cat:expense.food.lunch',
      'cat:expense.transport.taxi',
      'cat:expense.housing.rent',
      'cat:expense.shopping.clothing',
    ]);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: _PickerHost(view: view),
      ),
    );
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('open-expense')));
    await settle(tester);
    await shot(tester, 'freq01_expense_picker');

    expect(find.text('选择类目'), findsOneWidget);
    expect(find.text('常用'), findsOneWidget);
    expect(find.text('早餐'), findsOneWidget);
    expect(find.text('午餐'), findsOneWidget);
    expect(find.text('打车'), findsOneWidget);
    expect(find.text('房租'), findsOneWidget);
    expect(find.text('服饰'), findsOneWidget);
    // 未分类仍是下方列表的第一格。
    expect(find.text('未分类'), findsOneWidget);
    // 常用区在大类第一行上方。
    expect(
      tester.getTopLeft(find.text('常用')).dy,
      lessThan(tester.getTopLeft(find.text('餐饮')).dy),
    );

    // 没有子项的类目点一下就返回并关闭弹层。
    await tester.tap(find.text('早餐'));
    await settle(tester);
    await shot(tester, 'freq02_expense_selected');
    expect(find.text('选择类目'), findsNothing);
    expect(find.text('结果：cat:expense.food.breakfast / clear=false'), findsOneWidget);

    // 有子项的大类只展开二级，弹层不关；再点没有子项的子类才返回。
    await tester.tap(find.byKey(const ValueKey('open-expense')));
    await settle(tester);
    await tester.tap(find.text('餐饮'));
    await settle(tester);
    await shot(tester, 'freq03_expense_expanded');
    expect(find.text('选择类目'), findsOneWidget);
    expect(find.text('已选：餐饮'), findsOneWidget);

    // 常用区与展开的二级里都有「午餐」，这里点二级里的那条。
    await tester.tap(find.text('午餐').last);
    await settle(tester);
    await shot(tester, 'freq04_expense_confirmed');
    expect(find.text('选择类目'), findsNothing);
    expect(find.text('结果：cat:expense.food.lunch / clear=false'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('open-income')));
    await settle(tester);
    await shot(tester, 'freq05_income_picker');
    expect(find.text('常用'), findsOneWidget);
    expect(find.text('工资'), findsWidgets);
    expect(find.text('早餐'), findsNothing);
  });
}
