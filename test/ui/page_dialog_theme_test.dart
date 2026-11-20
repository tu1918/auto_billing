import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/page_themes.dart';

void main() {
  testWidgets('页面作用域内弹窗带页面主题色，作用域外保持全局', (tester) async {
    final tokens = parseThemeTokens('''
{
  "schema": 4, "id": "dlg", "name": "弹层", "version": 1,
  "light": {"seed": "#123E35"},
  "pages": {"reports": {"light": {"seed": "#3557A8"}}}
}
''');
    final themes = LedgerPageThemes(tokens: tokens);
    final global = themes
        .themeFor(ThemePageKind.transactions, Brightness.light)
        .colorScheme
        .primary
        .toARGB32();
    int? capturedPrimary;
    int? outsidePrimary;

    await tester.pumpWidget(
      MaterialApp(
        theme: themes.themeFor(
          ThemePageKind.transactions,
          Brightness.light,
        ),
        home: Builder(
          builder: (pageContext) => Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 作用域内：所在页为 reports，弹窗应带页面配色。
                  LedgerPageThemeScope(
                    kind: ThemePageKind.reports,
                    themes: themes,
                    child: Builder(
                      builder: (scopedContext) => TextButton(
                        key: const ValueKey('page-open'),
                        onPressed: () => showLedgerDialog<void>(
                          context: scopedContext,
                          builder: (dialogContext) => AlertDialog(
                            title: const Text('页面弹窗'),
                            actions: [
                              TextButton(
                                onPressed: () {
                                  capturedPrimary = Theme.of(dialogContext)
                                      .colorScheme
                                      .primary
                                      .toARGB32();
                                  Navigator.of(dialogContext).pop();
                                },
                                child: const Text('ok'),
                              ),
                            ],
                          ),
                        ),
                        child: const Text('open'),
                      ),
                    ),
                  ),
                  // 作用域外：helper 等价普通 showDialog，吃 MaterialApp 全局主题。
                  Builder(
                    builder: (plainContext) => TextButton(
                      key: const ValueKey('global-open'),
                      onPressed: () => showLedgerDialog<void>(
                        context: plainContext,
                        builder: (dialogContext) => AlertDialog(
                          title: const Text('全局弹窗'),
                          actions: [
                            TextButton(
                              onPressed: () {
                                outsidePrimary = Theme.of(dialogContext)
                                    .colorScheme
                                    .primary
                                    .toARGB32();
                                Navigator.of(dialogContext).pop();
                              },
                              child: const Text('ok'),
                            ),
                          ],
                        ),
                      ),
                      child: const Text('open-global'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('page-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ok'));
    await tester.pumpAndSettle();
    expect(capturedPrimary, isNot(global));

    await tester.tap(find.byKey(const ValueKey('global-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ok'));
    await tester.pumpAndSettle();
    expect(outsidePrimary, global);
  });

  testWidgets('页面作用域内的底部弹层同样带页面主题色', (tester) async {
    final tokens = parseThemeTokens('''
{
  "schema": 4, "id": "sheet", "name": "弹层", "version": 1,
  "light": {"seed": "#123E35"},
  "pages": {"reports": {"light": {"seed": "#3557A8"}}}
}
''');
    final themes = LedgerPageThemes(tokens: tokens);
    final global = themes
        .themeFor(ThemePageKind.transactions, Brightness.light)
        .colorScheme
        .primary
        .toARGB32();
    int? capturedPrimary;

    await tester.pumpWidget(
      MaterialApp(
        theme: themes.themeFor(
          ThemePageKind.transactions,
          Brightness.light,
        ),
        home: LedgerPageThemeScope(
          kind: ThemePageKind.reports,
          themes: themes,
          child: Builder(
            builder: (scopedContext) => Scaffold(
              body: Center(
                child: TextButton(
                  key: const ValueKey('sheet-open'),
                  onPressed: () => showLedgerModalBottomSheet<void>(
                    context: scopedContext,
                    builder: (sheetContext) => Padding(
                      padding: const EdgeInsets.all(24),
                      child: TextButton(
                        onPressed: () {
                          capturedPrimary = Theme.of(sheetContext)
                              .colorScheme
                              .primary
                              .toARGB32();
                          Navigator.of(sheetContext).pop();
                        },
                        child: const Text('ok'),
                      ),
                    ),
                  ),
                  child: const Text('open-sheet'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('sheet-open')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ok'));
    await tester.pumpAndSettle();
    expect(capturedPrimary, isNot(global));
  });
}
