import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/ports/txn_notifier.dart';
import 'package:flowledger/ui/widgets/new_txn_notification_card.dart';

final class FakeNotifier implements TxnNotifier {
  FakeNotifier(this.state);

  NotifyState state;
  bool grantOnRequest = true;
  int requests = 0;
  int opens = 0;

  @override
  Future<NotifyState> status() async => state;

  @override
  Future<bool> requestPermission() async {
    requests++;
    if (grantOnRequest) state = NotifyState.granted;
    return state == NotifyState.granted;
  }

  @override
  Future<void> openSettings() async => opens++;

  @override
  Future<bool> notifyNewTxns(int count, {String? txnId}) async => true;

  @override
  Stream<String> get openTxnRequests => const Stream.empty();

  @override
  Future<String?> takePendingTxnId() async => null;

  @override
  Future<bool> notifyWechatTransfer({
    required String title,
    required String body,
  }) async => true;
}

Future<void> pumpCard(WidgetTester tester, TxnNotifier notifier) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: NewTxnNotificationCard(notifier: notifier),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('未开启时显示入口，开启后变成已开启', (tester) async {
    final notifier = FakeNotifier(NotifyState.denied);
    await pumpCard(tester, notifier);

    expect(find.text('新流水提醒'), findsOneWidget);
    expect(find.text('未开启'), findsOneWidget);
    expect(find.text('开启通知'), findsNothing);

    await tester.tap(find.text('新流水提醒'));
    await tester.pumpAndSettle();
    expect(find.text('开启通知'), findsOneWidget);
    await tester.tap(find.text('开启通知'));
    await tester.pumpAndSettle();

    expect(notifier.requests, 1);
    expect(find.text('已开启'), findsOneWidget);
    expect(find.text('开启通知'), findsNothing);
  });

  testWidgets('开启失败时提示到系统设置里打开', (tester) async {
    final notifier = FakeNotifier(NotifyState.denied)..grantOnRequest = false;
    await pumpCard(tester, notifier);
    await tester.tap(find.text('新流水提醒'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('开启通知'));
    await tester.pumpAndSettle();

    expect(find.text('系统通知未开启，可在「系统设置」里打开'), findsOneWidget);
    expect(find.text('未开启'), findsOneWidget);
  });

  testWidgets('已开启时系统设置入口可用', (tester) async {
    final notifier = FakeNotifier(NotifyState.granted);
    await pumpCard(tester, notifier);

    expect(find.text('已开启'), findsOneWidget);
    await tester.tap(find.text('新流水提醒'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('系统设置'));
    await tester.pumpAndSettle();

    expect(notifier.opens, 1);
  });

  testWidgets('平台不支持通知时整张卡隐藏', (tester) async {
    await pumpCard(tester, FakeNotifier(NotifyState.unsupported));

    expect(find.text('新流水提醒'), findsNothing);
  });
}
