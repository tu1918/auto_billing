import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/usecases/planning.dart';
import 'package:flowledger/domain/model/planning.dart';
import 'package:flowledger/infra/device/unsupported_device_bridge.dart';
import 'package:flowledger/ui/pages/planning_page.dart';
import 'package:flowledger/ui/pages/settings_page.dart';

import '../support/planning_test_support.dart';
import 'phone_viewport.dart';

void main() {
  testWidgets('PP-01 未来收支页显示预计流水与添加入口', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await PlanningUseCase(session: session).addFutureFlow(
      direction: PlanDirection.outflow,
      title: '下月房租',
      amountCents: 500000,
      expectedAt: DateTime(2026, 12, 5),
    );

    await tester.pumpWidget(MaterialApp(home: PlanningPage(session: session)));
    await tester.pumpAndSettle();

    expect(find.text('未来收支'), findsOneWidget);
    expect(find.text('下月房租'), findsOneWidget);
    expect(find.textContaining('5000.00'), findsWidgets);
    expect(find.byKey(const ValueKey('planning-add')), findsOneWidget);
  });

  testWidgets('PP-02 设置账本区显示未来收支入口', (tester) async {
    usePhoneHeight(tester);
    final (session, _) = await planningSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            opCount: 0,
            dataDirectory: '/tmp/ledger',
            device: const UnsupportedDeviceBridge(),
            session: session,
            showAppBar: false,
          ),
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('settings-planning')),
      300,
    );
    expect(find.text('未来收支'), findsOneWidget);
  });
}
