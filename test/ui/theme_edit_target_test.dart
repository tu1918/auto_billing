import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_customize_scope.dart';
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

Widget _host({
  ThemeEditSession? session,
  ThemeCustomizeStart? onStart,
  required Widget body,
}) {
  Widget child = Scaffold(body: body);
  if (session != null) {
    child = ThemeEditScope(notifier: session, child: child);
  } else if (onStart != null) {
    child = ThemeCustomizeScope(enabled: true, onStart: onStart, child: child);
  }
  return MaterialApp(theme: buildLedgerTheme(Brightness.light, null), home: child);
}

void main() {
  testWidgets('长按可编辑组件把类别交给编辑入口', (tester) async {
    ThemeComponentKind? started;
    await tester.pumpWidget(
      _host(
        onStart: (kind, anchor) => started = kind,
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
    expect(started, ThemeComponentKind.assetsCard);
  });

  testWidgets('长按空白处把页面背景交给编辑入口', (tester) async {
    var called = false;
    ThemeComponentKind? started = ThemeComponentKind.card;
    await tester.pumpWidget(
      _host(
        onStart: (kind, anchor) {
          called = true;
          started = kind;
        },
        body: const ThemeEditBackground(child: SizedBox.expand()),
      ),
    );

    await tester.longPressAt(tester.getCenter(find.byType(SizedBox)));
    await tester.pump();
    expect(called, isTrue);
    expect(started, isNull);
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
              child: Container(
                width: 160,
                height: 90,
                color: Colors.white,
              ),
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
