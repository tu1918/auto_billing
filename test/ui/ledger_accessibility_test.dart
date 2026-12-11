import 'package:flutter/cupertino.dart'
    show CupertinoAlertDialog, CupertinoDialogAction;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/theme/theme_tokens.dart';
import 'package:flowledger/ui/theme/ledger_theme.dart';
import 'package:flowledger/ui/widgets/ledger_backdrop.dart';
import 'package:flowledger/ui/widgets/ledger_form_dialog.dart';
import 'package:flowledger/ui/widgets/ledger_glass_surface.dart';

const _cupertino = '''
{
  "schema": 1,
  "id": "cupertino-controls",
  "name": "Cupertino 控件",
  "version": 1,
  "light": {"seed": "#007AFF"},
  "components": {"controlStyle": "cupertino"}
}
''';

const _deepWhale = '''
{
  "schema": 1,
  "id": "whale-bg",
  "name": "深鲸背景",
  "version": 1,
  "light": {"seed": "#123E35"},
  "background": {"motif": "deep-whale", "opacity": 0.9, "blur": 10}
}
''';

Widget _wrap(Widget child, {bool reduceEffects = false}) => MaterialApp(
  theme: buildLedgerTheme(),
  home: MediaQuery(
    data: MediaQueryData(highContrast: reduceEffects),
    child: Scaffold(body: Center(child: child)),
  ),
);

void main() {
  testWidgets('G-01 玻璃表面默认保留毛玻璃模糊', (tester) async {
    await tester.pumpWidget(
      _wrap(
        SizedBox(
          width: 120,
          height: 80,
          child: LedgerGlassSurface(
            color: Colors.white,
            radius: 12,
            blurSigma: 8,
            child: const Text('卡片'),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('G-02 减弱透明度时玻璃表面不模糊且底色不透明', (tester) async {
    await tester.pumpWidget(
      _wrap(
        SizedBox(
          width: 120,
          height: 80,
          child: LedgerGlassSurface(
            color: const Color(0xFFEFEFEF),
            radius: 12,
            blurSigma: 8,
            child: const Text('卡片'),
          ),
        ),
        reduceEffects: true,
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    final box = tester.widget<DecoratedBox>(
      find
          .ancestor(of: find.text('卡片'), matching: find.byType(DecoratedBox))
          .last,
    );
    final color = (box.decoration as BoxDecoration).color!;
    expect(color.alpha, 255);
  });

  testWidgets('G-03 减弱透明度时背景层不模糊且恢复不透明', (tester) async {
    Widget page({required bool reduce}) => MaterialApp(
      theme: buildLedgerTheme(Brightness.light, parseThemeTokens(_deepWhale)),
      home: MediaQuery(
        data: MediaQueryData(highContrast: reduce),
        child: Scaffold(body: LedgerBackdrop(child: const Text('内容'))),
      ),
    );
    await tester.pumpWidget(page(reduce: false));
    expect(find.byKey(const ValueKey('ledger-backdrop-blur')), findsOneWidget);
    final normalOpacity = tester.widget<Opacity>(
      find.byKey(const ValueKey('ledger-backdrop-opacity')),
    );
    expect(normalOpacity.opacity, closeTo(0.9, 0.001));

    await tester.pumpWidget(page(reduce: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ledger-backdrop-blur')), findsNothing);
    final reduced = tester.widget<Opacity>(
      find.byKey(const ValueKey('ledger-backdrop-opacity')),
    );
    expect(reduced.opacity, 1.0);
  });

  testWidgets('F-07 Cupertino token 下表单对话框用 Cupertino 形态', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(Brightness.light, parseThemeTokens(_cupertino)),
        home: const Scaffold(
          body: Center(
            child: LedgerFormDialog(
              title: Text('测试对话框'),
              confirmLabel: '保存',
              onConfirm: _noop,
              child: Text('字段'),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('保存'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
  });

  testWidgets('F-11 Cupertino 分支为 Material 内容提供祖先', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(Brightness.light, parseThemeTokens(_cupertino)),
        home: const Scaffold(
          body: Center(
            child: LedgerFormDialog(
              title: Text('测试对话框'),
              confirmLabel: '保存',
              onConfirm: _noop,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(decoration: InputDecoration(labelText: '金额')),
                  ListTile(
                    leading: Icon(Icons.event_outlined),
                    title: Text('日期'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // Material 组件在 CupertinoAlertDialog 里正常构建（无 No Material 祖先错误）
    expect(tester.takeException(), isNull);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(ListTile), findsOneWidget);
    // 内容被透明 Material 包裹，保持 Cupertino 外观
    final material = tester.widget<Material>(
      find
          .ancestor(of: find.byType(TextField), matching: find.byType(Material))
          .first,
    );
    expect(material.type, MaterialType.transparency);
  });

  testWidgets('F-08 Cupertino 下 onConfirm 为空时确认动作禁用', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLedgerTheme(Brightness.light, parseThemeTokens(_cupertino)),
        home: const Scaffold(
          body: Center(
            child: LedgerFormDialog(
              title: Text('测试对话框'),
              confirmLabel: '保存',
              child: Text('字段'),
            ),
          ),
        ),
      ),
    );
    final action = tester.widget<CupertinoDialogAction>(
      find.widgetWithText(CupertinoDialogAction, '保存'),
    );
    expect(action.onPressed, isNull);
  });
}

void _noop() {}
