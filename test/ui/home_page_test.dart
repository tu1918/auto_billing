import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/domain/model/ledger_view.dart';
import 'package:flowledger/ui/pages/home_page.dart';

void main() {
  testWidgets('空账本显示总资产、就绪状态与数据目录', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          view: LedgerView.empty(),
          opCount: 0,
          dataDirectory: '/data/user/0/com.tuxjie.flowledger/files/ledger',
        ),
      ),
    );

    expect(find.text('流水账本'), findsOneWidget);
    expect(find.text('¥ 0.00'), findsOneWidget);
    expect(find.text('账本已就绪'), findsOneWidget);
    expect(find.text('op 记录 0 条'), findsOneWidget);
    expect(
      find.text('/data/user/0/com.tuxjie.flowledger/files/ledger'),
      findsOneWidget,
    );
  });

  testWidgets('有导入入口时，点击会回调', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          view: LedgerView.empty(),
          opCount: 0,
          dataDirectory: '/tmp/ledger',
          onImport: () => tapped = true,
        ),
      ),
    );

    await tester.tap(find.byTooltip('导入账单'));
    expect(tapped, isTrue);
  });

  testWidgets('有账户认领入口时，点击会回调', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          view: LedgerView.empty(),
          opCount: 0,
          dataDirectory: '/tmp/ledger',
          onManageAccounts: () => tapped = true,
        ),
      ),
    );

    await tester.tap(find.byTooltip('账户认领'));
    expect(tapped, isTrue);
  });
}
