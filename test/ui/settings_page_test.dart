import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ui/pages/settings_page.dart';

import 'fake_device_bridge.dart';

Widget settings({required bool showMaintenance}) => MaterialApp(
  home: SettingsPage(
    opCount: 3,
    dataDirectory: '/data/ledger',
    device: FakeDeviceBridge(),
    showMaintenance: showMaintenance,
  ),
);

void main() {
  testWidgets('release 形态不显示维护与诊断区块', (tester) async {
    await tester.pumpWidget(settings(showMaintenance: false));
    await tester.pumpAndSettle();

    expect(find.text('自动记账'), findsOneWidget);
    expect(find.text('高级'), findsNothing);
    expect(find.text('本地数据'), findsNothing);
    expect(find.text('账本、采集原文与日志只存在本机。'), findsOneWidget);
  });

  testWidgets('debug 形态显示本地数据', (tester) async {
    await tester.pumpWidget(settings(showMaintenance: true));
    await tester.pumpAndSettle();

    expect(find.text('本地数据'), findsOneWidget);
    expect(find.text('op 记录 3 条'), findsOneWidget);
    expect(find.text('/data/ledger'), findsOneWidget);
  });
}
