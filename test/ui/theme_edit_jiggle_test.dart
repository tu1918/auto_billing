import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/theme/theme_edit_scope.dart';
import 'package:flowledger/ui/theme/theme_edit_session.dart';
import 'package:flowledger/ui/widgets/theme_edit_jiggle.dart';
import 'package:flowledger/ui/widgets/theme_edit_target.dart';

ThemeEditSession _session({ThemeComponentKind? selected}) => ThemeEditSession(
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
)..select(selected);

class _JiggleHarness extends StatefulWidget {
  const _JiggleHarness({required this.session, required this.children});

  final ThemeEditSession session;
  final List<Widget> children;

  @override
  State<_JiggleHarness> createState() => _JiggleHarnessState();
}

class _JiggleHarnessState extends State<_JiggleHarness>
    with TickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );

  @override
  void initState() {
    super.initState();
    _controller.value = 0.25;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ThemeEditJiggle(
    controller: _controller,
    child: ThemeEditScope(
      notifier: widget.session,
      child: Column(
        children: [
          for (final child in widget.children)
            SizedBox(height: 60, child: child),
        ],
      ),
    ),
  );
}

Transform? _rotationOf(WidgetTester tester, ThemeComponentKind kind) {
  for (final element in find.byType(ThemeEditTarget).evaluate()) {
    final target = element.widget as ThemeEditTarget;
    if (target.kind != kind) continue;
    final transforms = tester
        .widgetList<Transform>(
          find.descendant(
            of: find.byWidget(target),
            matching: find.byType(Transform),
          ),
        )
        .toList();
    return transforms.isEmpty ? null : transforms.first;
  }
  return null;
}

void main() {
  testWidgets('编辑态未选中目标随共享控制器旋转，选中的不转', (tester) async {
    final session = _session(selected: ThemeComponentKind.card);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: _JiggleHarness(
          session: session,
          children: const [
            ThemeEditTarget(
              kind: ThemeComponentKind.card,
              child: SizedBox(width: 40, height: 40),
            ),
            ThemeEditTarget(
              kind: ThemeComponentKind.txnRow,
              child: SizedBox(width: 40, height: 40),
            ),
          ],
        ),
      ),
    );
    await tester.pump();

    // 选中的 card：无旋转；未选中的 txnRow：有旋转矩阵。
    expect(_rotationOf(tester, ThemeComponentKind.card), isNull);
    final rotated = _rotationOf(tester, ThemeComponentKind.txnRow);
    expect(rotated, isNotNull);
    expect(rotated!.transform.storage, isNot(Matrix4.identity().storage));
    // 未选中目标不再画角标文字
    expect(find.text('卡片'), findsNothing);
    expect(find.text('流水行'), findsNothing);
  });

  testWidgets('无抖动作用域时目标保持原样', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(),
        home: ThemeEditScope(
          notifier: _session(),
          child: const Scaffold(
            body: ThemeEditTarget(
              kind: ThemeComponentKind.card,
              child: SizedBox(width: 40, height: 40),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      tester.widgetList<Transform>(
        find.descendant(
          of: find.byType(ThemeEditTarget),
          matching: find.byType(Transform),
        ),
      ),
      isEmpty,
    );
  });
}
