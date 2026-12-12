import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/home_toolbar.dart';
import 'package:flowledger/ui/widgets/home_toolbar.dart';

void main() {
  testWidgets('溢出工具栏菜单只显示图标并按配置打开动作', (tester) async {
    final actions = <HomeToolbarItem>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              HomeToolbar(
                settings: const HomeToolbarSettings(
                  collapsed: HomeToolbarItem.values,
                ),
                unreadCount: 2,
                onAction: actions.add,
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('home-toolbar-trigger')));
    await tester.pumpAndSettle();
    expect(find.text('通知'), findsNothing);
    expect(find.text('主题编辑'), findsNothing);
    expect(find.text('本月周期性收支'), findsNothing);
    expect(find.text('批量操作'), findsNothing);
    expect(find.byIcon(Icons.notifications_outlined), findsOne);
    expect(find.byIcon(Icons.palette_outlined), findsOne);
    expect(find.byIcon(Icons.event_repeat_outlined), findsOne);
    expect(find.byIcon(Icons.checklist_rtl), findsOne);

    await tester.tap(
      find.byKey(const ValueKey('home-toolbar-item-notifications')),
    );
    await tester.pumpAndSettle();

    expect(actions, [HomeToolbarItem.notifications]);
  });

  testWidgets('工具栏不显示被隐藏的动作', (tester) async {
    final actions = <HomeToolbarItem>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              HomeToolbar(
                settings: const HomeToolbarSettings(
                  pinned: [HomeToolbarItem.notifications],
                  hidden: [
                    HomeToolbarItem.themeEdit,
                    HomeToolbarItem.recurring,
                    HomeToolbarItem.batch,
                  ],
                ),
                onAction: actions.add,
              ),
            ],
          ),
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey('home-toolbar-flat-notifications')),
      findsOne,
    );
    expect(
      find.byKey(const ValueKey('home-toolbar-item-themeEdit')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('home-toolbar-item-recurring')),
      findsNothing,
    );
  });

  testWidgets('常驻工具栏只显示图标并直接打开动作', (tester) async {
    final actions = <HomeToolbarItem>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              HomeToolbar(
                settings: const HomeToolbarSettings(
                  pinned: [
                    HomeToolbarItem.notifications,
                    HomeToolbarItem.themeEdit,
                  ],
                ),
                onAction: actions.add,
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('home-toolbar-flat-themeEdit')));
    await tester.pump();

    expect(actions, [HomeToolbarItem.themeEdit]);
    expect(find.text('主题编辑'), findsNothing);
    expect(find.byIcon(Icons.palette_outlined), findsOne);
  });

  testWidgets('收起工具栏进溢出菜单', (tester) async {
    final actions = <HomeToolbarItem>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              HomeToolbar(
                settings: const HomeToolbarSettings(
                  pinned: [HomeToolbarItem.notifications],
                  collapsed: [HomeToolbarItem.recurring, HomeToolbarItem.batch],
                ),
                onAction: actions.add,
              ),
            ],
          ),
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey('home-toolbar-flat-notifications')),
      findsOne,
    );
    expect(
      find.byKey(const ValueKey('home-toolbar-flat-recurring')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('home-toolbar-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-toolbar-item-recurring')));
    await tester.pumpAndSettle();

    expect(actions, [HomeToolbarItem.recurring]);
  });

  testWidgets('常驻项全部直接显示，收起为空时不显示溢出符号', (tester) async {
    tester.view.physicalSize = const Size(400, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              HomeToolbar(
                settings: const HomeToolbarSettings(
                  pinned: HomeToolbarItem.values,
                ),
                onAction: (item) {},
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('home-toolbar-trigger')), findsNothing);
    for (final item in HomeToolbarItem.values) {
      expect(find.byKey(ValueKey('home-toolbar-flat-${item.name}')), findsOne);
    }
  });
}
