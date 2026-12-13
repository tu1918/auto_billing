import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/theme_edit_target.dart';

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

Widget _host({ThemeEditSession? session, required Widget body}) {
  Widget child = Scaffold(body: body);
  if (session != null) {
    child = ThemeEditScope(notifier: session, child: child);
  }
  return MaterialApp(
    theme: buildLedgerTheme(Brightness.light, null),
    home: child,
  );
}

void main() {
  testWidgets('普通态长按组件不再进入外观编辑', (tester) async {
    await tester.pumpWidget(
      _host(
        body: const Center(
          child: ThemeEditTarget(
            kind: ThemeComponentKind.assetsCard,
            child: SizedBox(width: 160, height: 90),
          ),
        ),
      ),
    );

    await tester.longPress(find.byType(ThemeEditTarget));
    await tester.pump();
  });

  testWidgets('普通态长按空白不再进入外观编辑', (tester) async {
    await tester.pumpWidget(
      _host(body: ThemeEditBackground(child: const SizedBox.expand())),
    );

    await tester.longPressAt(tester.getCenter(find.byType(SizedBox)));
    await tester.pump();
  });

  testWidgets('编辑态长按组件选中类别，点空白回到页面背景', (tester) async {
    final session = _session();
    await tester.pumpWidget(
      _host(
        session: session,
        body: ThemeEditBackground(
          child: Center(
            child: ThemeEditTarget(
              kind: ThemeComponentKind.card,
              child: Container(width: 160, height: 90, color: Colors.white),
            ),
          ),
        ),
      ),
    );

    await tester.longPress(find.byType(ThemeEditTarget));
    await tester.pump();
    expect(session.selected, ThemeComponentKind.card);

    await tester.tapAt(const Offset(12, 12));
    await tester.pump();
    expect(session.selected, isNull);
  });
}
