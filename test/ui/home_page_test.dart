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
}
