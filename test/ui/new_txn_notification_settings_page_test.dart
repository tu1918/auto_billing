import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flowledger/application/usecases/ui_prefs.dart';
import 'package:flowledger/infra/store/file_ui_prefs_store.dart';
import 'package:flowledger/ports/txn_notifier.dart';
import 'package:flowledger/ports/ui_prefs.dart';
import 'package:flowledger/ui/account_tracking_scope.dart';
import 'package:flowledger/ui/pages/new_txn_notification_settings_page.dart';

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
  Future<bool> notifyAccountConfirmation(int count, {String? txnId}) async =>
      true;

  @override
  Stream<String> get openTxnRequests => const Stream.empty();

  @override
  Future<String?> takePendingTxnId() async => null;

  @override
  Future<bool> notifyWechatTransfer({
    required String title,
    required String body,
  }) async => true;

  @override
  Future<bool> notifyCaptureMissed() async => true;
}

Future<void> pumpCard(
  WidgetTester tester,
  TxnNotifier notifier, {
  UiPrefsUseCase? prefs,
  bool accountTrackingEnabled = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AccountTrackingScope(
        enabled: accountTrackingEnabled,
        child: NewTxnNotificationSettingsPage(
          notifier: notifier,
          prefs: prefs ?? UiPrefsUseCase(store: MemoryUiPrefsStore()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('设置页直接按通知类型给开关', (tester) async {
    final notifier = FakeNotifier(NotifyState.denied);
    final store = MemoryUiPrefsStore();
    final prefs = UiPrefsUseCase(store: store);
    await pumpCard(tester, notifier, prefs: prefs);

    expect(find.text('支出账户确认通知'), findsOneWidget);
    expect(find.text('新流水通知'), findsOneWidget);
    expect(find.text('微信转账通知'), findsOneWidget);
    expect(find.text('未识别到流水通知'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('notify-newTxn')));
    await tester.pumpAndSettle();

    expect(prefs.isNotificationEnabled(TxnNotifyType.newTxn), isFalse);
    expect(
      (await store.loadNotificationTypes()),
      isNot(contains(TxnNotifyType.newTxn)),
    );
  });

  testWidgets('全部开启且系统允许时保留设置页', (tester) async {
    final notifier = FakeNotifier(NotifyState.granted);
    await pumpCard(tester, notifier);

    expect(find.text('支出账户确认通知'), findsOneWidget);
  });

  testWidgets('系统通知关闭时可以开启，仍可打开系统设置', (tester) async {
    final notifier = FakeNotifier(NotifyState.denied)..grantOnRequest = false;
    await pumpCard(tester, notifier);

    expect(find.text('系统通知未开启，下面的开关暂时不会发出提醒。'), findsOneWidget);
    await tester.tap(find.text('开启通知'));
    await tester.pumpAndSettle();

    expect(notifier.requests, 1);
    expect(find.text('系统通知未开启，可在「系统设置」里打开'), findsOneWidget);

    await tester.tap(find.text('系统设置'));
    await tester.pumpAndSettle();
    expect(notifier.opens, 1);
  });

  testWidgets('账户关闭时不提供账户确认通知类型', (tester) async {
    await pumpCard(
      tester,
      FakeNotifier(NotifyState.granted),
      accountTrackingEnabled: false,
    );

    expect(find.text('支出账户确认通知'), findsNothing);
    expect(find.text('新流水通知'), findsOneWidget);
    expect(find.text('微信转账通知'), findsOneWidget);
    expect(find.text('未识别到流水通知'), findsOneWidget);
  });

  testWidgets('平台不支持通知时显示不可用说明', (tester) async {
    await pumpCard(tester, FakeNotifier(NotifyState.unsupported));

    expect(find.text('当前平台不支持新流水提醒。'), findsOneWidget);
  });
}
