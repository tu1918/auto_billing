import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/home_toolbar.dart';
import 'package:flowledger/ui/widgets/home_toolbar.dart';

void main() {
  testWidgets('下拉工具栏按配置打开动作', (tester) async {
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
    await tester.tap(
      find.byKey(const ValueKey('home-toolbar-item-notifications')),
    );
    await tester.pumpAndSettle();

    expect(actions, [HomeToolbarItem.notifications]);
  });

  testWidgets('下拉工具栏不显示被隐藏的动作', (tester) async {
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

    await tester.tap(find.byKey(const ValueKey('home-toolbar-trigger')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('home-toolbar-item-notifications')),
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

  testWidgets('平铺工具栏常驻项直接打开动作', (tester) async {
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
                  layout: HomeToolbarLayout.flat,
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
  });

  testWidgets('平铺工具栏收起项进溢出菜单', (tester) async {
    final actions = <HomeToolbarItem>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              HomeToolbar(
                settings: const HomeToolbarSettings(
                  pinned: [HomeToolbarItem.notifications],
                  collapsed: [
                    HomeToolbarItem.recurring,
                    HomeToolbarItem.batch,
                  ],
                  layout: HomeToolbarLayout.flat,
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
    await tester.tap(find.byKey(const ValueKey('home-toolbar-flat-overflow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-toolbar-item-recurring')));
    await tester.pumpAndSettle();

    expect(actions, [HomeToolbarItem.recurring]);
  });

  testWidgets('平铺工具栏常驻过多时放不下的并入溢出菜单', (tester) async {
    final actions = <HomeToolbarItem>[];
    tester.view.physicalSize = const Size(140, 720);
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
                  layout: HomeToolbarLayout.flat,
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
    await tester.tap(find.byKey(const ValueKey('home-toolbar-flat-overflow')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('home-toolbar-item-recurring')));
    await tester.pumpAndSettle();

    expect(actions, [HomeToolbarItem.recurring]);
  });
}
