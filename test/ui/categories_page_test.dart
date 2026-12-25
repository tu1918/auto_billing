import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/session/ledger_session.dart';
import 'package:flowledger/core/clock.dart';
import 'package:flowledger/domain/model/category.dart';
import 'package:flowledger/infra/store/memory_store.dart';
import 'package:flowledger/ui/category_visuals.dart';
import 'package:flowledger/ui/pages/categories_page.dart';

final t0 = DateTime(2026, 11, 10, 12);

final class FixedClock implements Clock {
  @override
  DateTime now() => t0;
}

final class SeqIdGen implements IdGen {
  int _next = 0;

  @override
  String newId() => 'id-${_next++}';
}

Future<LedgerSession> _session() async {
  final session = LedgerSession(
    store: MemoryStore(),
    clock: FixedClock(),
    idGen: SeqIdGen(),
    deviceId: 'dev',
  );
  await session.load();
  return session;
}

void main() {
  testWidgets('类目页可以新增大类并切换收入类目', (tester) async {
    final session = await _session();

    await tester.pumpWidget(
      MaterialApp(home: CategoriesPage(session: session)),
    );
    await tester.pumpAndSettle();

    expect(find.text('餐饮'), findsOneWidget);
    expect(find.text('工资'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('page-tool-add-category')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '宠物');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(
      session.view.categories
          .rootsOf(CategoryKind.expense)
          .any((category) => category.name == '宠物'),
      isTrue,
    );

    await tester.tap(find.text('收入'));
    await tester.pumpAndSettle();
    expect(find.text('工资'), findsWidgets);
    expect(find.text('餐饮'), findsNothing);
  });

  testWidgets('新建类目时可以同时选自定义图标', (tester) async {
    final session = await _session();

    await tester.pumpWidget(
      MaterialApp(home: CategoriesPage(session: session)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('page-tool-add-category')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '宠物');
    await tester.tap(find.byKey(const ValueKey('category-icon-pick')));
    await tester.pumpAndSettle();

    expect(find.text('选择图标'), findsOneWidget);
    final pet = find.byKey(const ValueKey('category-icon-option-pet'));
    await tester.ensureVisible(pet);
    await tester.pumpAndSettle();
    await tester.tap(pet);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final created = session.view.categories
        .rootsOf(CategoryKind.expense)
        .firstWhere((category) => category.name == '宠物');
    expect(created.iconKey, 'pet');
    expect(categoryIconOf(created), Icons.pets);
  });

  testWidgets('新建类目可以选常用 emoji 图标', (tester) async {
    final session = await _session();

    await tester.pumpWidget(
      MaterialApp(home: CategoriesPage(session: session)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('page-tool-add-category')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '零食铺');
    await tester.tap(find.byKey(const ValueKey('category-icon-pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-icon-mode-emoji')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-emoji-option-🍔')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final created = session.view.categories
        .rootsOf(CategoryKind.expense)
        .firstWhere((category) => category.name == '零食铺');
    expect(created.iconKey, 'emoji:🍔');
    expect(categoryEmojiOfKey(created.iconKey), '🍔');
    expect(isCategoryEmojiKey(created.iconKey), isTrue);
  });

  testWidgets('可以输入自定义 emoji 作为类目图标', (tester) async {
    final session = await _session();

    await tester.pumpWidget(
      MaterialApp(home: CategoriesPage(session: session)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('page-tool-add-category')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '独角兽');
    await tester.tap(find.byKey(const ValueKey('category-icon-pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-icon-mode-emoji')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('category-emoji-input')),
      '🦄',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('category-emoji-use')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    final created = session.view.categories
        .rootsOf(CategoryKind.expense)
        .firstWhere((category) => category.name == '独角兽');
    expect(created.iconKey, 'emoji:🦄');
    expect(categoryEmojiOfKey(created.iconKey), '🦄');
  });

  testWidgets('内置类目可以通过详情页更多操作更换图标并恢复默认', (tester) async {
    final session = await _session();

    await tester.pumpWidget(
      MaterialApp(home: CategoriesPage(session: session)),
    );
    await tester.pumpAndSettle();

    // 整行点进类目详情，更换图标收在右上角「更多操作」。
    await tester.tap(
      find.byKey(const ValueKey('category-row-cat:expense.food')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('category-detail-page')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-detail-icon')));
    await tester.pumpAndSettle();

    final pet = find.byKey(const ValueKey('category-icon-option-pet'));
    await tester.ensureVisible(pet);
    await tester.pumpAndSettle();
    await tester.tap(pet);
    await tester.pumpAndSettle();

    var food = session.view.categories.byId('cat:expense.food')!;
    expect(food.iconKey, 'pet');
    expect(categoryIconOf(food), Icons.pets);

    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-detail-icon')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('category-icon-option-default')),
    );
    await tester.pumpAndSettle();

    food = session.view.categories.byId('cat:expense.food')!;
    expect(food.iconKey, isNull);
    expect(categoryIconOf(food), Icons.restaurant);
  });

  testWidgets('类目整行进详情，详情更多操作里新增小类、改名、停用与恢复', (tester) async {
    final session = await _session();

    await tester.pumpWidget(
      MaterialApp(home: CategoriesPage(session: session)),
    );
    await tester.pumpAndSettle();

    // 列表行只做预览：没有三点菜单，整行点进类目详情。
    expect(
      find.byKey(const ValueKey('category-menu-cat:expense.food')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey('category-row-cat:expense.food')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('category-detail-page')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('category-detail-child-cat:expense.food.lunch')),
      findsOneWidget,
    );

    // 新增小类
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-detail-add-child')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '夜宵');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(
      session.view.categories
          .childrenOf('cat:expense.food')
          .any((category) => category.name == '夜宵'),
      isTrue,
    );
    expect(find.text('夜宵'), findsWidgets);

    // 改名
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-detail-rename')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '吃喝');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(session.view.categories.byId('cat:expense.food')!.name, '吃喝');
    expect(find.text('吃喝'), findsWidgets);

    // 停用 → 恢复
    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-detail-archive')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '停用'));
    await tester.pumpAndSettle();
    expect(
      session.view.categories.byId('cat:expense.food')!.archived,
      isTrue,
    );

    await tester.tap(find.byKey(const ValueKey('page-tool-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-detail-archive')));
    await tester.pumpAndSettle();
    expect(
      session.view.categories.byId('cat:expense.food')!.archived,
      isFalse,
    );
  });

  testWidgets('emoji 类目图标在固定尺寸徽章里居中', (tester) async {
    const category = Category(
      id: 'cat:emoji',
      name: '零食铺',
      kind: CategoryKind.expense,
      iconKey: 'emoji:🍔',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              key: const ValueKey('emoji-badge'),
              width: 36,
              height: 36,
              child: categoryIconWidget(category, size: 36 * 0.52),
            ),
          ),
        ),
      ),
    );

    final emojiRect = tester.getRect(find.text('🍔'));
    final badgeRect = tester.getRect(find.byKey(const ValueKey('emoji-badge')));
    expect(emojiRect.width, lessThan(badgeRect.width));
    expect(emojiRect.height, lessThan(badgeRect.height));
    expect(emojiRect.center.dx, closeTo(badgeRect.center.dx, 0.5));
    expect(emojiRect.center.dy, closeTo(badgeRect.center.dy, 0.5));
  });
}
