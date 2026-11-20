import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/pinch_to_edit_detector.dart';
import 'package:flowledger/ui/widgets/theme_edit_preview.dart';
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

void main() {
  testWidgets('双指捏合触发进入编辑，单指拖动不触发', (tester) async {
    var count = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PinchToEditDetector(
          onPinch: () => count++,
          child: const SizedBox.expand(),
        ),
      ),
    );

    final one = await tester.startGesture(const Offset(100, 100));
    await one.moveTo(const Offset(100, 300));
    await one.up();
    await tester.pump();
    expect(count, 0);

    final first = await tester.startGesture(const Offset(100, 100));
    final second = await tester.startGesture(const Offset(300, 300));
    await first.moveTo(const Offset(140, 140));
    await second.moveTo(const Offset(260, 260));
    await tester.pump();
    expect(count, 1);
    await first.up();
    await second.up();
  });

  testWidgets('目标登记矩形，可按位置命中类别', (tester) async {
    final session = _session();
    await tester.pumpWidget(
      ThemeEditScope(
        notifier: session,
        child: MaterialApp(
          theme: buildLedgerTheme(Brightness.light, null),
          home: Scaffold(
            body: ThemeEditTarget(
              kind: ThemeComponentKind.card,
              child: Container(height: 120, color: Colors.white),
            ),
          ),
        ),
      ),
    );

    final center = tester.getCenter(find.byType(ThemeEditTarget));
    expect(session.targetAt(center), ThemeComponentKind.card);
    expect(session.targetAt(const Offset(-10, -10)), isNull);
    // 角标文字已随抖动改版移除，目标不再画任何标签。
    expect(find.text('卡片'), findsNothing);
  });

  testWidgets('预览态冻结页面点击，点目标只选中类别', (tester) async {
    final session = _session();
    var taps = 0;
    await tester.pumpWidget(
      ThemeEditScope(
        notifier: session,
        child: MaterialApp(
          theme: buildLedgerTheme(Brightness.light, null),
          home: ThemeEditPreview(
            session: session,
            pages: [
              Scaffold(
                body: Center(
                  child: ThemeEditTarget(
                    kind: ThemeComponentKind.card,
                    child: ElevatedButton(
                      onPressed: () => taps++,
                      child: const Text('点我'),
                    ),
                  ),
                ),
              ),
              for (var i = 0; i < 3; i++) const SizedBox.expand(),
            ],
            initialPage: 0,
            onPageChanged: (_) {},
            chrome: const SizedBox.shrink(),
            panel: const SizedBox(height: 60),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    final center = tester.getCenter(find.text('点我'));
    expect(session.targetAt(center), ThemeComponentKind.card);

    await tester.tap(find.text('点我'), warnIfMissed: false);
    await tester.pump();
    expect(session.selected, ThemeComponentKind.card);
    expect(taps, 0);
  });
}
