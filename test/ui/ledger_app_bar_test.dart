import 'package:flowledger/ui/widgets/ledger_app_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('顶栏 Material 动作与页面工具同为 44pt', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: LedgerAppBar(
            title: const Text('测试'),
            automaticallyImplyLeading: false,
            actions: [
              IconButton(
                key: const ValueKey('appbar-action'),
                tooltip: '说明',
                onPressed: () {},
                icon: const Icon(Icons.help_outline),
              ),
            ],
          ),
        ),
      ),
    );

    expect(
      tester.getSize(find.byKey(const ValueKey('appbar-action'))),
      const Size(44, 44),
    );
    expect(tester.getSize(find.byIcon(Icons.help_outline)), const Size(20, 20));
  });
}
