import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/domain/rules/category_classify.dart';
import 'package:flowledger/ui/widgets/category_picker_sheet.dart';

const _tree = CategoryTree(nodes: builtInCategories);

/// 带一个没有下级的大类，用来验证「没有子项就直接返回」。
const _treeWithLeafRoot = CategoryTree(
  nodes: [
    ...builtInCategories,
    Category(
      id: 'cat:expense.standalone',
      name: '独苗',
      kind: CategoryKind.expense,
      builtIn: true,
    ),
  ],
);

final _frequentSection = find.byKey(
  const ValueKey('category-frequent-section'),
);

class _PickerHost extends StatefulWidget {
  const _PickerHost({
    required this.frequentCategoryIds,
    this.kind = CategoryKind.expense,
    this.tree = _tree,
  });

  final List<String> frequentCategoryIds;
  final CategoryKind kind;
  final CategoryTree tree;

  @override
  State<_PickerHost> createState() => _PickerHostState();
}

class _PickerHostState extends State<_PickerHost> {
  String _result = '无';

  Future<void> _open() async {
    final choice = await showCategoryPicker(
      context,
      tree: widget.tree,
      kind: widget.kind,
      frequentCategoryIds: widget.frequentCategoryIds,
    );
    if (!mounted) return;
    setState(() {
      _result = choice == null ? '取消' : '${choice.id} / ${choice.clear}';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              key: const ValueKey('open-picker'),
              onPressed: _open,
              child: const Text('打开类目弹层'),
            ),
            Text('结果：$_result'),
          ],
        ),
      ),
    );
  }
}

Future<void> _pumpPicker(
  WidgetTester tester, {
  required List<String> frequentCategoryIds,
  CategoryKind kind = CategoryKind.expense,
  CategoryTree tree = _tree,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: _PickerHost(
        frequentCategoryIds: frequentCategoryIds,
        kind: kind,
        tree: tree,
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open-picker')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('常用区在类目第一行上方，和下方列表用分隔线分开', (tester) async {
    await _pumpPicker(
      tester,
      frequentCategoryIds: const [
        'cat:expense.food.lunch',
        'cat:expense.transport.taxi',
      ],
    );

    expect(find.text('选择类目'), findsOneWidget);
    expect(_frequentSection, findsOneWidget);
    expect(
      find.descendant(of: _frequentSection, matching: find.text('常用')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _frequentSection, matching: find.text('午餐')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _frequentSection, matching: find.text('打车')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _frequentSection, matching: find.byType(Divider)),
      findsOneWidget,
    );

    // 常用区在未分类/大类第一行上方，常用项按传入顺序从左到右排列。
    final frequentTop = tester.getTopLeft(_frequentSection).dy;
    final gridTop = tester.getTopLeft(find.text('未分类')).dy;
    expect(frequentTop, lessThan(gridTop));
    expect(
      tester.getCenter(find.text('午餐')).dx,
      lessThan(tester.getCenter(find.text('打车')).dx),
    );
    // 常用项在上方，不替换下方列表：大类仍然可见。
    expect(find.text('餐饮'), findsOneWidget);
    expect(find.text('交通'), findsOneWidget);
  });

  testWidgets('点常用项里没有子项的类目，直接返回选择并关闭弹层', (tester) async {
    await _pumpPicker(
      tester,
      frequentCategoryIds: const ['cat:expense.food.lunch'],
    );

    await tester.tap(find.text('午餐'));
    await tester.pumpAndSettle();

    expect(find.text('选择类目'), findsNothing);
    expect(find.text('结果：cat:expense.food.lunch / false'), findsOneWidget);
  });

  testWidgets('点没有子项的大类，直接返回选择并关闭弹层', (tester) async {
    await _pumpPicker(tester, frequentCategoryIds: const [], tree: _treeWithLeafRoot);

    await tester.tap(find.text('独苗'));
    await tester.pumpAndSettle();

    expect(find.text('选择类目'), findsNothing);
    expect(find.text('结果：cat:expense.standalone / false'), findsOneWidget);
  });

  testWidgets('点有子项的大类只展开二级，弹层不关闭，可再按确定选大类', (
    tester,
  ) async {
    await _pumpPicker(tester, frequentCategoryIds: const []);

    await tester.tap(find.text('餐饮'));
    await tester.pumpAndSettle();

    // 有下级的大类只展开，不直接返回。
    expect(find.text('选择类目'), findsOneWidget);
    expect(find.text('已选：餐饮'), findsOneWidget);
    expect(find.text('午餐'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '确定'));
    await tester.pumpAndSettle();

    expect(find.text('选择类目'), findsNothing);
    expect(find.text('结果：cat:expense.food / false'), findsOneWidget);
  });

  testWidgets('展开二级后点没有子项的子类，直接返回并关闭弹层', (tester) async {
    await _pumpPicker(tester, frequentCategoryIds: const []);

    await tester.tap(find.text('餐饮'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('午餐'));
    await tester.pumpAndSettle();

    expect(find.text('选择类目'), findsNothing);
    expect(find.text('结果：cat:expense.food.lunch / false'), findsOneWidget);
  });

  testWidgets('没有常用类目时不显示常用区', (tester) async {
    await _pumpPicker(tester, frequentCategoryIds: const []);

    expect(find.text('常用'), findsNothing);
    expect(_frequentSection, findsNothing);
    expect(find.text('未分类'), findsOneWidget);
    expect(find.text('餐饮'), findsOneWidget);
  });

  testWidgets('未知、停用或另一收支类型的类目不会进常用区', (tester) async {
    await _pumpPicker(
      tester,
      frequentCategoryIds: const [
        'cat:income.salary',
        'cat:unknown',
        'cat:expense.food.breakfast',
      ],
    );

    expect(_frequentSection, findsOneWidget);
    expect(
      find.descendant(of: _frequentSection, matching: find.text('早餐')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: _frequentSection, matching: find.text('工资')),
      findsNothing,
    );
    // 常用区只显示过滤后的一个类目。
    expect(
      find.descendant(of: _frequentSection, matching: find.byType(InkWell)),
      findsOneWidget,
    );
  });
}
