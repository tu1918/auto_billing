import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ui/widgets/ledger_form_dialog.dart';

Future<void> _pumpDialog(
  WidgetTester tester, {
  String confirmLabel = '保存',
  Key? confirmKey,
  VoidCallback? onConfirm,
  double? contentWidth,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => LedgerFormDialog(
                  title: const Text('测试对话框'),
                  confirmLabel: confirmLabel,
                  confirmKey: confirmKey,
                  onConfirm: onConfirm,
                  contentWidth: contentWidth,
                  child: const TextField(key: ValueKey('form-field')),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('F-01 渲染标题、表单内容与取消/确认按钮', (tester) async {
    await _pumpDialog(tester, confirmLabel: '记还款');
    expect(find.text('测试对话框'), findsOneWidget);
    expect(find.byKey(const ValueKey('form-field')), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('记还款'), findsOneWidget);
  });

  testWidgets('F-02 点取消返回 null 并关闭', (tester) async {
    Object? popped;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  popped = await showDialog<Object?>(
                    context: context,
                    builder: (_) => LedgerFormDialog(
                      title: const Text('测试对话框'),
                      confirmLabel: '保存',
                      child: const SizedBox.shrink(),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(popped, isNull);
    expect(find.text('测试对话框'), findsNothing);
  });

  testWidgets('F-03 点确认触发 onConfirm', (tester) async {
    var confirmed = 0;
    await _pumpDialog(tester, onConfirm: () => confirmed++);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(confirmed, 1);
  });

  testWidgets('F-04 onConfirm 为空时确认按钮禁用', (tester) async {
    await _pumpDialog(tester, onConfirm: null);
    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '保存'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('F-05 confirmKey 落在确认按钮上', (tester) async {
    await _pumpDialog(tester, confirmKey: const ValueKey('form-save'));
    expect(find.byKey(const ValueKey('form-save')), findsOneWidget);
  });

  testWidgets('F-06 contentWidth 限制内容宽度', (tester) async {
    await _pumpDialog(tester, contentWidth: 440);
    final sizedBox = tester.widget<SizedBox>(
      find.ancestor(
        of: find.byKey(const ValueKey('form-field')),
        matching: find.byType(SizedBox),
      ).first,
    );
    expect(sizedBox.width, 440);
  });
}
