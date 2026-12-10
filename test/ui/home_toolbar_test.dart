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
                  items: HomeToolbarItem.values,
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

  testWidgets('平铺工具栏直接打开动作', (tester) async {
    final actions = <HomeToolbarItem>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              HomeToolbar(
                settings: const HomeToolbarSettings(
                  items: [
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

  testWidgets('平铺工具栏空间不足时保留溢出菜单', (tester) async {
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
                  items: HomeToolbarItem.values,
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
