import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/theme_edit_panel.dart';
import 'package:flowledger/ui/widgets/theme_edit_tray.dart';

import 'fake_device_bridge.dart';

ThemeEditSession _session() => ThemeEditSession(
  initial: const ThemeDraft(
    tokens: ThemeTokens(
      id: 'custom',
      name: '我的主题',
      version: 1,
      light: ThemePalette(seed: 0xFF123E35),
      dark: ThemePalette(seed: 0xFF9BD4BD),
    ),
  ),
  editingBrightness: Brightness.light,
);

Widget _tray(
  ThemeEditSession session, {
  required ValueChanged<double> onDragBy,
  required VoidCallback onDragEnd,
  bool compact = false,
  VoidCallback? onToggleCompact,
}) {
  return MaterialApp(
    theme: buildLedgerTheme(),
    home: ThemeEditScope(
      notifier: session,
      child: Scaffold(
        body: AnimatedBuilder(
          animation: session,
          builder: (context, _) => Align(
            alignment: Alignment.bottomCenter,
            child: ThemeEditTray(
              session: session,
              device: FakeDeviceBridge(),
              height: 360,
              onDragBy: onDragBy,
              onDragEnd: onDragEnd,
              onCancel: () {},
              onConfirm: () {},
              saving: false,
              compact: compact,
              onToggleCompact: onToggleCompact,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('手机宽度自定义种子色并保存时工具条不溢出', (tester) async {
    tester.view.physicalSize = const Size(1125, 2442);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = _session();
    final saving = ValueNotifier(false);
    addTearDown(saving.dispose);
    await tester.pumpWidget(
      AnimatedBuilder(
        animation: Listenable.merge([session, saving]),
        builder: (context, _) => MaterialApp(
          theme: buildLedgerTheme(Brightness.light, session.renderDraft.tokens),
          home: ThemeEditScope(
            notifier: session,
            child: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ThemeEditTray(
                  session: session,
                  device: FakeDeviceBridge(),
                  height: 350,
                  onDragBy: (_) {},
                  onDragEnd: () {},
                  onCancel: () {},
                  onConfirm: () => saving.value = true,
                  saving: saving.value,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final seed = find.byKey(const ValueKey('theme-page-seed-custom'));
    await tester.ensureVisible(seed);
    await tester.pump();
    await tester.tap(seed);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('color-hex')), '2F7DF6');
    await tester.tap(find.byKey(const ValueKey('color-confirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(
      session.draft.tokens.pages[ThemePageKind.transactions]!.lightSeed,
      0xFF2F7DF6,
    );
  });

  testWidgets('本页种子色使用无级自定义调色而非固定预设', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = _session();
    await tester.pumpWidget(_tray(session, onDragBy: (_) {}, onDragEnd: () {}));

    expect(find.byKey(const ValueKey('theme-page-seed-0')), findsNothing);
    final custom = find.byKey(const ValueKey('theme-page-seed-custom'));
    expect(custom, findsOneWidget);
    await tester.tap(custom);
    await tester.pumpAndSettle();

    expect(find.text('色相'), findsOneWidget);
    expect(find.text('饱和度'), findsOneWidget);
    expect(find.text('明度'), findsOneWidget);
    expect(find.text('常用颜色'), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('color-hex')), '2F7DF6');
    await tester.tap(find.byKey(const ValueKey('color-confirm')));
    await tester.pumpAndSettle();

    expect(
      session.draft.tokens.pages[ThemePageKind.transactions]!.lightSeed,
      0xFF2F7DF6,
    );
    expect(find.text('#2F7DF6'), findsOneWidget);
  });

  testWidgets('托盘按选中组件直接列出全部配置', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = _session()..select(ThemeComponentKind.assetsCard);
    await tester.pumpWidget(_tray(session, onDragBy: (_) {}, onDragEnd: () {}));

    expect(find.text('总资产卡片'), findsOneWidget);
    expect(find.text('背景色'), findsOneWidget);
    // 细节项不再折叠在「更多设置」后面。
    expect(find.text('细节'), findsOneWidget);
    expect(find.text('边框宽度'), findsOneWidget);
    expect(find.text('更多设置'), findsNothing);

    // 工具条始终留一个「应用背景」入口，密集页面不必找空白处。
    await tester.tap(find.byKey(const ValueKey('theme-edit-background')));
    await tester.pump();
    expect(session.selected, isNull);
    expect(find.text('本页：流水'), findsOneWidget);
  });

  testWidgets('拖动把手调整托盘高度，松手后回调', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = _session();
    final drags = <double>[];
    var ended = 0;
    await tester.pumpWidget(
      _tray(session, onDragBy: drags.add, onDragEnd: () => ended++),
    );

    await tester.drag(
      find.byKey(const ValueKey('theme-edit-tray-handle')),
      const Offset(0, -60),
    );
    await tester.pump();
    expect(drags.fold<double>(0, (sum, dy) => sum + dy), lessThan(0));
    expect(ended, 1);
  });

  testWidgets('收起态只留工具条，面板保持挂载，把手可展开', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = _session();
    var toggles = 0;
    await tester.pumpWidget(
      _tray(
        session,
        onDragBy: (_) {},
        onDragEnd: () {},
        compact: true,
        onToggleCompact: () => toggles++,
      ),
    );

    expect(
      find.byKey(const ValueKey('theme-edit-tray-compact')),
      findsOneWidget,
    );
    expect(find.text('本页：流水'), findsNothing);
    // 面板仍在树上，只是不占空间，状态不会丢。
    expect(find.byType(ThemeEditPanel, skipOffstage: false), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('theme-edit-tray-handle')));
    expect(toggles, 1);
  });

  testWidgets('托盘收起和展开会平滑过渡高度', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = _session();
    var compact = false;
    late StateSetter rebuild;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemeEditScope(
          notifier: session,
          child: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return Align(
                  alignment: Alignment.bottomCenter,
                  child: ThemeEditTray(
                    session: session,
                    device: FakeDeviceBridge(),
                    height: 360,
                    onDragBy: (_) {},
                    onDragEnd: () {},
                    onCancel: () {},
                    onConfirm: () {},
                    saving: false,
                    compact: compact,
                    onToggleCompact: () {},
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tray = find.byType(ThemeEditTray);
    final expandedHeight = tester.getSize(tray).height;

    rebuild(() => compact = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final closingHeight = tester.getSize(tray).height;
    expect(closingHeight, lessThan(expandedHeight));
    expect(closingHeight, greaterThan(120));
    await tester.pumpAndSettle();
    final compactHeight = tester.getSize(tray).height;
    expect(compactHeight, lessThan(closingHeight));

    rebuild(() => compact = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final openingHeight = tester.getSize(tray).height;
    expect(openingHeight, greaterThan(compactHeight));
    expect(openingHeight, lessThan(expandedHeight));
    await tester.pumpAndSettle();
    expect(tester.getSize(tray).height, closeTo(expandedHeight, 0.5));
  });
}
