import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/theme_edit_jiggle.dart';
import 'package:flowledger/ui/widgets/theme_edit_preview.dart';
import 'package:flowledger/ui/widgets/theme_edit_target.dart';

ThemeDraft _draft() => const ThemeDraft(
  tokens: ThemeTokens(
    id: 'custom',
    name: '我的主题',
    version: 1,
    light: ThemePalette(seed: 0xFF123E35),
    dark: ThemePalette(seed: 0xFF9BD4BD),
  ),
);

void main() {
  testWidgets('预览是卡片流：无缩略图条，滑动换页并同步 session.page', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    final changed = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemeEditScope(
          notifier: session,
          child: ThemeEditPreview(
            session: session,
            pages: [
              for (final _ in ThemePageKind.values) const SizedBox.expand(),
            ],
            initialPage: 0,
            onPageChanged: changed.add,
            chrome: const SizedBox.shrink(),
            panel: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('theme-edit-page-strip')), findsNothing);
    expect(find.byType(PageView), findsOneWidget);
    // 预览层挂共享抖动控制器，目标因此会旋转。
    expect(find.byType(ThemeEditJiggle), findsOneWidget);
    expect(session.page, ThemePageKind.transactions);
    await tester.fling(find.byType(PageView), const Offset(-400, 0), 600);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(session.page, ThemePageKind.accounts);
    expect(changed, [1]);
    expect(session.selected, isNull);
  });

  testWidgets('点按 carousel 命中登记目标选中组件', (tester) async {
    final session = ThemeEditSession(
      initial: _draft(),
      editingBrightness: Brightness.light,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemeEditScope(
          notifier: session,
          child: ThemeEditPreview(
            session: session,
            pages: [
              const Scaffold(
                body: Center(
                  child: ThemeEditTarget(
                    kind: ThemeComponentKind.card,
                    child: SizedBox(width: 120, height: 80),
                  ),
                ),
              ),
              for (var i = 0; i < 3; i++) const SizedBox.expand(),
            ],
            initialPage: 0,
            onPageChanged: (_) {},
            chrome: const SizedBox.shrink(),
            panel: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    final center = tester.getRect(find.byType(ThemeEditTarget)).center;
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 100));
    expect(session.selected, ThemeComponentKind.card);
  });

}
