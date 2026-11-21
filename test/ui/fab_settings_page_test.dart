import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/domain/model/fab_settings.dart';
import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/ui/pages/fab_settings_page.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_fab.dart';

void main() {
  testWidgets('切换显示方式、图标与位置后保存到偏好', (tester) async {
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: FabSettingsPage(prefs: prefs),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('隐藏'));
    await tester.pumpAndSettle();

    final fab = find.byType(LedgerFab);
    await tester.drag(fab, const Offset(-80, -120));
    await tester.pumpAndSettle();

    final icon = find.byKey(const ValueKey('fab-icon-payments_rounded'));
    await tester.scrollUntilVisible(
      icon,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(icon);
    await tester.pumpAndSettle();
    await tester.tap(icon);
    await tester.pumpAndSettle();

    final save = find.byKey(const ValueKey('fab-save'));
    await tester.scrollUntilVisible(
      save,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    final saved = prefs.fabSettings;
    expect(saved.visibility, FabVisibility.hidden);
    expect(saved.icon, 'payments_rounded');
    expect(saved.x, lessThan(1));
    expect(saved.y, lessThan(1));
  });

  testWidgets('恢复默认会把位置与外观一起复位', (tester) async {
    final store = MemoryUiPrefsStore()
      ..fabSettings = const FabSettings(
        visibility: FabVisibility.always,
        x: 0.2,
        y: 0.3,
        icon: 'paid_rounded',
        size: 80,
        shape: FabShape.square,
      );
    final prefs = UiPrefsUseCase(store: store);
    await prefs.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: FabSettingsPage(prefs: prefs),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('fab-reset')));
    await tester.pumpAndSettle();
    final save = find.byKey(const ValueKey('fab-save'));
    await tester.scrollUntilVisible(
      save,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();

    final saved = prefs.fabSettings;
    expect(saved.visibility, FabVisibility.followShell);
    expect(saved.icon, 'add_rounded');
    expect(saved.size, 56);
    expect(saved.x, 1);
    expect(saved.y, 1);
  });

  testWidgets('加号颜色跟随种子色，页面不再提供单独配色', (tester) async {
    final theme = buildLedgerTheme(
      Brightness.light,
      const ThemeTokens(
        id: 'custom',
        name: '我的主题',
        version: 1,
        light: ThemePalette(seed: 0xFFB3472E),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Scaffold(
          body: Center(
            child: LedgerFab(settings: FabSettings(), onPressed: _noop),
          ),
        ),
      ),
    );

    final material = tester.widget<Material>(
      find.descendant(
        of: find.byType(LedgerFab),
        matching: find.byType(Material),
      ),
    );
    final roles = theme.extension<LedgerColorRoles>()!;
    expect(material.color, roles.theme);
    expect(
      tester.widget<Icon>(find.byIcon(Icons.add_rounded)).color,
      roles.onTheme,
    );

    final prefs = UiPrefsUseCase(store: MemoryUiPrefsStore());
    await prefs.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: FabSettingsPage(prefs: prefs),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('颜色跟随页面种子色，不单独设置'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('颜色跟随页面种子色，不单独设置'), findsOneWidget);
    expect(find.text('按钮颜色'), findsNothing);
    expect(find.text('图标颜色'), findsNothing);
  });
}

void _noop() {}
